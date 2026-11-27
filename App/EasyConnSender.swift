import Foundation
import Network
import AVFoundation

/// 实验性 Windows 亿连明文子集：邀请后由仪表反向连接、按需拉取真实 CarPlay 视频。
final class EasyConnSender {
    enum ConnectionState { case disconnected, connecting, connected }
    private var connectionState = ConnectionState.disconnected
    var onConnectionState: ((ConnectionState) -> Void)?
    private final class Channel {
        let connection: NWConnection
        let port: UInt16
        var buffer = Data()
        var phase = 0
        var pending = 0
        var receivedPackets = 0
        var lastCommand: UInt32?
        var lastBodyLength = 0
        init(_ connection: NWConnection, port: UInt16) { self.connection = connection; self.port = port }
    }
    private let queue = DispatchQueue(label: "TDSCarKit.easyConn", qos: .userInitiated)
    private var listeners: [UInt16: NWListener] = [:]
    private var channels: [UUID: Channel] = [:]
    private var invitation: NWConnection?
    private var invitationBuffer = Data()
    private var generation = UUID()
    private var configurationID = UUID()
    private var host = ""
    private var invitationPort: UInt16 = 10930
    private var ready = Set<UInt16>()
    private var accepted = false
    private var started = false
    private var capture: EasyConnWire.Capture?
    private var h264: [Data] = []
    private var h264Bytes = 0
    // 独立于仪表连接保存当前完整 GOP，静止画面也可供后来加入的解码器起播。
    private var startupGOP: [Data] = []
    private var startupBytes = 0
    private var awaitingKeyframe = true
    private var dimensions = CMVideoDimensions(width: 0, height: 0)
    private var sourceFormat: CMFormatDescription?
    private var usingPlaceholder = false
    private var received = 0
    private var sent = 0
    private var sentBytes = 0
    private var lastStatus = TimeInterval(0)
    private var lastStatisticsLog = TimeInterval(0)
    private var heartbeat: DispatchSourceTimer?
    private var statusText = "等待开始 H.264 投屏"
    private let slots = DispatchSemaphore(value: 6)
    var onLog: ((String) -> Void)?
    var onStatus: ((String, Bool) -> Void)?
    var onNeedsKeyframe: (() -> Void)?
    var onButton: ((InstrumentButtonEvent) -> Void)?

    func start(host: String, invitationPort: UInt16 = 10930) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            do {
                self.host = try EasyConnInvitation.ipv4(host)
                guard invitationPort > 0 else { throw EasyConnWire.Failure.invalid("仪表邀请端口无效") }
                self.invitationPort = invitationPort
                self.log("连接诊断：仪表目标=\(self.host):\(invitationPort)，手机监听=10922/10921/10920，进程=\(ProcessInfo.processInfo.processIdentifier)，会话=\(self.generation.uuidString.prefix(8))")
                self.setConnectionState(.connecting)
                let run = self.generation
                self.status("正在准备手机投屏端口…", running: true)
                for port: UInt16 in [10922, 10921, 10920] {
                    let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
                    self.listeners[port] = listener
                    listener.stateUpdateHandler = { [weak self] state in
                        guard let self, self.generation == run else { return }
                        if case .ready = state {
                            self.ready.insert(port)
                            if self.ready.count == 3 { self.invite(run: run) }
                        } else if case .failed(let error) = state { self.fail("手机端口 \(port) 无法监听：\(error.localizedDescription)") }
                    }
                    listener.newConnectionHandler = { [weak self] in self?.accept($0, port: port, run: run) }
                    listener.start(queue: self.queue)
                }
                self.queue.asyncAfter(deadline: .now() + 25) { [weak self] in
                    guard let self, self.generation == run, self.connectionState != .connected else { return }
                    self.fail("协商超时：请确认仪表正在等待连接、两端同网且防火墙允许访问。")
                }
            } catch { self.fail(error.localizedDescription) }
        }
    }
    func stop() { queue.async { [weak self] in self?.stopOnQueue(); self?.status("仪表已断开", running: false) } }
    private func stopOnQueue() {
        if !listeners.isEmpty || !channels.isEmpty {
            log("发起连接清理：监听端口=\(listeners.keys.sorted())，反向通道=\(channels.count)，邀请连接=\(invitation != nil)")
        }
        generation = UUID(); configurationID = UUID()
        setConnectionState(.disconnected)
        heartbeat?.cancel(); heartbeat = nil
        invitation?.cancel(); invitation = nil; invitationBuffer = Data()
        listeners.values.forEach { $0.cancel() }; listeners = [:]; ready = []
        channels.values.forEach { $0.connection.cancel() }; channels = [:]
        capture = nil
        h264 = []; h264Bytes = 0; awaitingKeyframe = true; accepted = false; started = false
        received = 0; sent = 0; sentBytes = 0; lastStatus = 0; lastStatisticsLog = 0
    }
    private func status(_ message: String, running: Bool = true, summary: String? = nil) {
        statusText = message
        // 首页只展示连接结果；完整协商信息和帧数仍保留在诊断快照及日志中。
        let display = summary ?? (running ? (connectionState == .connected ? "连接正常" : "连接中") : "未连接")
        DispatchQueue.main.async { [weak self] in self?.onStatus?(display, running) }
    }
    private func setConnectionState(_ state: ConnectionState) {
        guard state != connectionState else { return }
        connectionState = state
        let run = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.queue.sync(execute: { self.generation == run && self.connectionState == state }) else { return }
            self.onConnectionState?(state)
        }
        if state == .connected { status(statusText) }
    }
    func connectionSnapshot() -> ConnectionState { queue.sync { connectionState } }
    func snapshot() -> (String, Bool) { queue.sync { (statusText, !listeners.isEmpty) } }
    private func log(_ message: String) {
        DiagnosticFileLog.shared.append("[亿连] " + message)
        DispatchQueue.main.async { [weak self] in self?.onLog?("亿连：" + message) }
    }
    /// 只记录包头元数据和有限的协商状态，不输出业务正文、密钥或视频载荷。
    private func channelDiagnostic(_ id: UUID, _ channel: Channel) -> String {
        let command = channel.lastCommand.map { String(format: "0x%08X", $0) } ?? "无"
        return "channel=\(id.uuidString.prefix(8)) port=\(channel.port) phase=\(channel.phase) packets=\(channel.receivedPackets) lastCmd=\(command) lastBytes=\(channel.lastBodyLength) buffered=\(channel.buffer.count)"
    }
    private func expectedControlCommand(_ phase: Int) -> String {
        switch phase {
        case 0: return "0x0030 版本协商（可选），或 0x0010 视频配置"
        case 1: return "0x0010 视频配置"
        case 2: return "0x0070 启动视频"
        default: return "控制协商已完成；拉帧应使用 10920/0x0072"
        }
    }
    private func fail(_ message: String) {
        let channels = self.channels.sorted { $0.value.port < $1.value.port }.map { channelDiagnostic($0.key, $0.value) }.joined(separator: "；")
        log("断开快照：会话=\(generation.uuidString.prefix(8)) target=\(host):\(invitationPort) accepted=\(accepted) started=\(started) capture=\(capture != nil) readyPorts=\(ready.sorted())；\(channels.isEmpty ? "无反向通道" : channels)")
        RuntimeDiagnostics.shared.record("亿连会话结束 uptime=\(ProcessInfo.processInfo.systemUptime)：\(message)")
        stopOnQueue(); log(message); status(message, running: false, summary: "连接异常")
    }
    func healthSummary() -> String {
        queue.sync { "亿连连接=\(channels.count) 视频包=\(sent) 待发视频=\(h264Bytes)B" }
    }
    private func needKeyframe() { DispatchQueue.main.async { [weak self] in self?.onNeedsKeyframe?() } }
    private func invite(run: UUID) {
        guard invitation == nil else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: invitationPort)!, using: .tcp)
        invitation = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.generation == run else { return }
            if case .ready = state {
                let body = try! JSONSerialization.data(withJSONObject: ["phoneType": "iPhone", "packageName": "local.tds.carkit"])
                connection.send(content: EasyConnWire.business(0x70000010, body), completion: .contentProcessed { [weak self] error in
                    guard let self, self.generation == run else { return }
                    if let error { self.fail("邀请发送失败：\(error.localizedDescription)") }
                    else { self.readInvitation(connection, run: run) }
                })
            } else if case .failed(let error) = state { self.fail("邀请连接失败：\(error.localizedDescription)") }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.generation == run, !self.accepted else { return }
            self.fail("仪表未确认邀请，请检查 TCP \(self.invitationPort) 和本地网络权限。")
        }
    }
    private func readInvitation(_ connection: NWConnection, run: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self, self.generation == run else { return }
            do {
                if let data { self.invitationBuffer.append(data) }
                guard self.invitationBuffer.count <= 65536 else { throw EasyConnWire.Failure.invalid("邀请应答过长") }
                if let packet = try EasyConnWire.next(&self.invitationBuffer, business: true) {
                    self.log(String(format: "邀请应答 cmd=0x%08X bytes=%d", packet.command, packet.body.count))
                    let json = try JSONSerialization.jsonObject(with: packet.body) as? [String: Any]
                    guard packet.command == 0x70000011, json?["status"] as? Bool == true else { throw EasyConnWire.Failure.invalid("仪表拒绝了连接邀请") }
                    self.accepted = true; connection.cancel(); self.invitation = nil
                    self.log("仪表已接受邀请，等待反向协商；尚不代表收到视频。")
                    if !self.started { self.status("仪表已接受，等待投屏协商…") }
                } else if done || error != nil { self.fail("邀请应答截断或连接断开") }
                else { self.readInvitation(connection, run: run) }
            } catch { self.fail(error.localizedDescription) }
        }
    }
    private func accept(_ connection: NWConnection, port: UInt16, run: UUID) {
        guard generation == run, case .hostPort(let peer, _) = connection.endpoint,
              "\(peer)" == host, channels.values.filter({ $0.port == port }).count < (port == 10922 ? 2 : 1) else { connection.cancel(); return }
        let id = UUID(); channels[id] = Channel(connection, port: port)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.generation == run else { return }
            if case .ready = state {
                self.log("仪表已连接手机端口 \(port)，对端=\(connection.endpoint)，channel=\(id.uuidString.prefix(8))，初始 phase=0")
                if port == 10920 && self.started { self.setConnectionState(.connected) }
                self.read(id, run: run)
            }
            else if case .failed(let error) = state { self.fail("通道 \(port) 连接失败：\(error)。请返回应用后重新连接仪表。") }
        }
        connection.start(queue: queue)
    }
    private func read(_ id: UUID, run: UUID) {
        guard let channel = channels[id] else { return }
        channel.connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            guard let self, self.generation == run else { return }
            do {
                if let data { channel.buffer.append(data) }
                guard channel.buffer.count <= 65536 else { throw EasyConnWire.Failure.invalid("请求缓冲区过长") }
                while let packet = try EasyConnWire.next(&channel.buffer, business: channel.port == 10922) {
                    try self.handle(packet, id: id)
                }
                if done || error != nil { self.fail("通道 \(channel.port) 已断开；请重新开始连接。") }
                else { self.read(id, run: run) }
            } catch {
                let headerLength = channel.port == 10922 ? 16 : 8
                let header = channel.buffer.count >= headerLength
                    ? channel.buffer.prefix(headerLength).map { String(format: "%02X", $0) }.joined(separator: " ") : "不足完整包头"
                self.log("通道解析或处理失败：\(self.channelDiagnostic(id, channel))，pendingHeader=\(header)，原因=\(error.localizedDescription)")
                self.fail(error.localizedDescription)
            }
        }
    }
    private func send(_ data: Data, id: UUID) {
        guard let channel = channels[id] else { return }
        guard channel.pending + data.count <= 8 * 1024 * 1024 else { fail("仪表读取过慢，发送队列已清理，请重新连接。"); return }
        channel.pending += data.count
        if channel.port == 10921, data.count >= 8 {
            log(String(format: "控制应答排队 channel=%@ port=%d phase=%d cmd=0x%04X bytes=%u", String(id.uuidString.prefix(8)), Int(channel.port), channel.phase, EasyConnWire.integer(data, 0, 2), EasyConnWire.integer(data, 2, 2)))
        } else if channel.port == 10922, data.count >= 16 {
            let command = EasyConnWire.integer(data, 0)
            if [UInt32(0x10001), 0x10011, 0x20001].contains(command) {
                log(String(format: "业务握手应答排队 channel=%@ phase=%d cmd=0x%08X bytes=%d", String(id.uuidString.prefix(8)), channel.phase, command, data.count - 16))
            }
        }
        let run = generation
        channel.connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self, self.generation == run else { return }
            channel.pending -= data.count
            if let error { self.fail("写入失败：\(error.localizedDescription)") }
        })
    }
    private func handle(_ packet: EasyConnWire.Packet, id: UUID) throws {
        guard let channel = channels[id] else { return }
        let command = packet.command
        channel.receivedPackets += 1; channel.lastCommand = command; channel.lastBodyLength = packet.body.count
        let previousPhase = channel.phase
        defer {
            if channel.phase != previousPhase {
                log("协商阶段变化：channel=\(id.uuidString.prefix(8)) port=\(channel.port) phase=\(previousPhase) → \(channel.phase)")
            }
        }
        if channel.port == 10921 {
            log(String(format: "控制协商收包 channel=%@ port=%d phase=%d cmd=0x%04X bytes=%d expected=%@", String(id.uuidString.prefix(8)), Int(channel.port), channel.phase, command, packet.body.count, expectedControlCommand(channel.phase)))
        } else if channel.port == 10922 && (channel.phase == 0 || command == 0x10010) {
            log(String(format: "业务握手收包 channel=%@ phase=%d cmd=0x%08X bytes=%d", String(id.uuidString.prefix(8)), channel.phase, command, packet.body.count))
        } else if channel.port == 10920 && channel.receivedPackets == 1 {
            log(String(format: "首次视频拉帧 channel=%@ cmd=0x%04X bytes=%d started=%@ capture=%@", String(id.uuidString.prefix(8)), command, packet.body.count, String(started), String(capture != nil)))
        }
        if channel.port == 10922 {
            if channel.phase == 0 {
                guard command == 0x10000 || command == 0x20000 else { throw EasyConnWire.Failure.invalid("业务握手顺序错误") }
                channel.phase = command == 0x10000 ? 1 : 2
                send(EasyConnWire.business(command + 1), id: id)
                if channel.phase == 2 { startHeartbeat(id) }
            } else if command == 0x10010, channel.phase == 1 {
                _ = try JSONSerialization.jsonObject(with: packet.body)
                // 使用标准端口和原始 Annex B 载荷；不声明官方 iOS RV 的 phoneOs 字段。
                let info = try JSONSerialization.data(withJSONObject: ["phoneType": "iPhone", "phoneName": "TDS Car Kit", "packageName": "local.tds.carkit", "supportFunction": 0, "token": 0] as [String: Any])
                send(EasyConnWire.business(0x10011, info), id: id)
            } else if command == 0x70000000 { send(EasyConnWire.business(0x70000001), id: id) }
            else if command != 0x70000001 {
                let observation = EasyConnWire.observeBusiness(packet)
                log(observation.message)
                if let button = EasyConnWire.buttonEvent(packet) {
                    send(EasyConnWire.business(0x10351), id: id)
                    let run = generation
                    DispatchQueue.main.async { [weak self] in self?.deliverButton(button, run: run) }
                    return
                }
                if let reply = observation.reply {
                    let body = reply == 0x80000020 ? Data("{\"errCode\":-2147483647}".utf8) : Data()
                    send(EasyConnWire.business(reply, body), id: id)
                }
            }
        } else if channel.port == 10921 {
            if command == 48, channel.phase == 0 {
                channel.phase = 1; send(EasyConnWire.control(49, EasyConnWire.little(5002) + EasyConnWire.little(1)), id: id)
            } else if command == 16, channel.phase == 0 || channel.phase == 1 {
                // 实际豪爵仪表可省略版本查询，直接发送同一格式的视频配置。
                if channel.phase == 0 { log("仪表未查询版本，直接发送视频配置；按直接配置流程继续协商。") }
                if packet.body.count == 32 {
                    log("视频配置字段：width=\(EasyConnWire.integer(packet.body, 0, 2)) height=\(EasyConnWire.integer(packet.body, 2, 2)) fps=\(EasyConnWire.integer(packet.body, 4)) encoder=\(EasyConnWire.integer(packet.body, 8)) bitrate=\(EasyConnWire.integer(packet.body, 20))")
                }
                let config = try EasyConnWire.Capture(packet.body)
                capture = config; configurationID = UUID(); h264 = []; h264Bytes = 0; awaitingKeyframe = true
                if !startupGOP.isEmpty {
                    h264 = startupGOP; h264Bytes = startupBytes; awaitingKeyframe = false
                    log("已准备当前真实 CarPlay 画面供仪表起播：\(startupGOP.count) 个 H.264 样本 / \(startupBytes) 字节。")
                }
                let reply: Data
                let width = dimensions.width > 0 ? dimensions.width : 1280
                let height = dimensions.height > 0 ? dimensions.height : 720
                reply = EasyConnWire.little(2) + EasyConnWire.little(UInt32(width), count: 2) + EasyConnWire.little(UInt32(height), count: 2)
                channel.phase = 2; send(EasyConnWire.control(17, reply), id: id)
                log("仪表请求：\(config.width)×\(config.height)，\(config.framesPerSecond) 帧/秒，\(config.bitrate) bit/s。")
                log("已协商 H.264：\(width)×\(height)；透传 CarPlay 原始码流，保留源分辨率、帧率和码率。")
                needKeyframe()
            } else if command == 112, channel.phase == 2 {
                started = true; channel.phase = 3; send(EasyConnWire.control(113), id: id)
                status("已协商，等待仪表拉取真实 CarPlay 视频…")
            } else {
                let detail = String(format: "cmd=0x%04X bytes=%d phase=%d expected=%@", command, packet.body.count, channel.phase, expectedControlCommand(channel.phase))
                throw EasyConnWire.Failure.invalid("控制命令或配置顺序不支持：" + detail)
            }
        } else {
            guard command == 114, packet.body.isEmpty, started, capture != nil else { throw EasyConnWire.Failure.invalid("视频请求需在协商启动之后") }
            let frame = h264.reduce(into: Data()) { $0.append($1) }; h264 = []; h264Bytes = 0
            guard frame.count <= EasyConnWire.maxPayload else { throw EasyConnWire.Failure.invalid("视频帧超过 4MB") }
            send(EasyConnWire.little(UInt32(frame.count)) + frame, id: id)
            guard channels[id] != nil else { return }
            if !frame.isEmpty { sent += 1; sentBytes += frame.count }
            reportStatistics()
        }
    }
    private func startHeartbeat(_ id: UUID) {
        heartbeat?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 4, repeating: 4)
        timer.setEventHandler { [weak self] in self?.send(EasyConnWire.business(0x70000000), id: id) }
        heartbeat = timer; timer.resume()
    }
    private func deliverButton(_ button: InstrumentButtonEvent, run: UUID) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard queue.sync(execute: { generation == run }) else { return }
        onButton?(button)
    }
    func enqueue(_ sample: CMSampleBuffer, keyframe: Bool) {
        guard slots.wait(timeout: .now()) == .success else {
            queue.async { [weak self] in
                self?.startupGOP = []; self?.startupBytes = 0
                self?.h264 = []; self?.h264Bytes = 0; self?.awaitingKeyframe = true; self?.needKeyframe()
            }
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.slots.signal() }
            if self.usingPlaceholder {
                guard keyframe else { self.needKeyframe(); return }
                self.resetVideoOnQueue()
                self.log("占位画面已切换为真实 CarPlay 关键帧。")
            }
            guard let format = CMSampleBufferGetFormatDescription(sample) else { return }
            if let previous = self.sourceFormat, !CMFormatDescriptionEqual(previous, otherFormatDescription: format) {
                self.h264 = []; self.h264Bytes = 0; self.awaitingKeyframe = true
                self.startupGOP = []; self.startupBytes = 0
                if !self.listeners.isEmpty { self.needKeyframe() }
            }
            self.sourceFormat = format
            self.dimensions = CMVideoFormatDescriptionGetDimensions(format)
            do {
                let annex = try Self.annexB(sample, keyframe: keyframe)
                if keyframe { self.startupGOP = []; self.startupBytes = 0 }
                if keyframe || !self.startupGOP.isEmpty {
                    if self.startupBytes + annex.count <= EasyConnWire.maxPayload && self.startupGOP.count < 120 {
                        self.startupGOP.append(annex); self.startupBytes += annex.count
                    } else {
                        // 不能只保留末尾 P 帧，否则后来加入的解码器会缺少参考帧。
                        self.startupGOP = []; self.startupBytes = 0; self.needKeyframe()
                    }
                }
                guard !self.listeners.isEmpty, self.capture != nil else { return }
                self.received += 1
                if self.awaitingKeyframe && !keyframe { return }
                if self.h264Bytes + annex.count > EasyConnWire.maxPayload || self.h264.count >= 120 {
                    self.h264 = []; self.h264Bytes = 0; self.awaitingKeyframe = true; self.needKeyframe()
                    if !keyframe { return }
                }
                self.awaitingKeyframe = false; self.h264.append(annex); self.h264Bytes += annex.count
            } catch {
                self.startupGOP = []; self.startupBytes = 0
                self.log("H.264 转换失败，等待关键帧。"); self.awaitingKeyframe = true; self.h264 = []; self.h264Bytes = 0; self.needKeyframe()
            }
        }
    }
    private func reportStatistics() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastStatus >= 2 else { return }
        lastStatus = now
        status("CarPlay 收帧 \(received) · 已发 \(sent) 帧 / \(sentBytes / 1024) KB\(sent == 0 ? " · 等待真实视频" : "")")
        if now - lastStatisticsLog >= 10 {
            lastStatisticsLog = now
            log("收到 CarPlay \(received) 帧，已提交发送 \(sent) 个视频包 / \(sentBytes) 字节")
        }
    }
    func resetVideo() {
        queue.async { [weak self] in self?.resetVideoOnQueue() }
    }
    private func resetVideoOnQueue() {
        h264 = []; h264Bytes = 0; awaitingKeyframe = true
        dimensions = CMVideoDimensions(width: 0, height: 0); sourceFormat = nil
        startupGOP = []; startupBytes = 0; usingPlaceholder = false
    }
    /// 占位帧不受实时视频丢帧限流影响；缓存供首次协商，只向已启动接收端发送一次。
    func enqueuePlaceholder(_ sample: CMSampleBuffer) {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                guard let format = CMSampleBufferGetFormatDescription(sample) else { throw EasyConnWire.Failure.invalid("占位帧缺少格式") }
                let annex = try Self.annexB(sample, keyframe: true)
                self.resetVideoOnQueue()
                self.sourceFormat = format; self.dimensions = CMVideoFormatDescriptionGetDimensions(format)
                self.usingPlaceholder = true; self.awaitingKeyframe = false
                self.startupGOP = [annex]; self.startupBytes = annex.count
                if self.capture != nil { self.h264 = [annex]; self.h264Bytes = annex.count }
                self.log("未开启 CarPlay：占位关键帧已缓存（\(self.dimensions.width)×\(self.dimensions.height)，\(annex.count) 字节），仅等待拉取一次。")
            } catch { self.log("占位帧准备失败：\(error.localizedDescription)") }
        }
    }
    static func annexB(_ sample: CMSampleBuffer, keyframe: Bool) throws -> Data {
        guard let format = CMSampleBufferGetFormatDescription(sample), let block = CMSampleBufferGetDataBuffer(sample) else { throw EasyConnWire.Failure.invalid("缺少压缩样本") }
        let length = CMBlockBufferGetDataLength(block)
        guard length > 0, length < EasyConnWire.maxPayload - 65536 else { throw EasyConnWire.Failure.invalid("H.264 样本过大") }
        var bytes = Data(count: length)
        guard bytes.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }) == noErr else { throw EasyConnWire.Failure.invalid("样本复制失败") }
        var result = Data()
        if keyframe {
            for index in 0...1 {
                var pointer: UnsafePointer<UInt8>?; var size = 0
                guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                    parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let pointer else { throw EasyConnWire.Failure.invalid("缺少 SPS/PPS") }
                result.append(Data([0, 0, 0, 1])); result.append(pointer, count: size)
            }
        }
        var offset = 0
        while offset < bytes.count {
            guard bytes.count - offset >= 4 else { throw EasyConnWire.Failure.invalid("AVCC 长度头截断") }
            let size = (0..<4).reduce(0) { ($0 << 8) | Int(bytes[offset + $1]) }; offset += 4
            guard size > 0, size <= bytes.count - offset else { throw EasyConnWire.Failure.invalid("AVCC NAL 长度错误") }
            result.append(Data([0, 0, 0, 1])); result.append(bytes.subdata(in: offset..<offset + size)); offset += size
        }
        // 为流式 Annex B 解析器提供当前 AU 的结束边界，不必等待下一张画面变化。
        // AUD 的 primary_pic_type=7 适用于任意图片类型；不添加、复制或重新编码画面。
        result.append(Data([0, 0, 0, 1, 0x09, 0xf0]))
        return result
    }
}
