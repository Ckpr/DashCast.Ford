import Foundation
import UIKit
import AVFoundation
import MediaPlayer

/// 记录音量和媒体命令；仅在显式开启实验时建立本应用的 Now Playing 测试会话。
final class MediaControlDiagnostics {
    private var testEnabled = false
    private var testPlayer: AVAudioPlayer?
    private let testToken = UUID()
    private var testAcquired = false
    private var savedCommandStates: [(MPRemoteCommand, Bool)] = []
    private var testTrack = 1
    private var started = false
    private var trace = MediaControlTrace()
    private var volumeObserver: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    private var commandTargets: [(MPRemoteCommand, Any)] = []

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !started else { return }; started = true
        observeVolume()
        let center = MPRemoteCommandCenter.shared()
        let commands: [(MediaControlTrace.Command, MPRemoteCommand)] = [(.play, center.playCommand), (.pause, center.pauseCommand),
            (.togglePlayPause, center.togglePlayPauseCommand), (.stop, center.stopCommand), (.nextTrack, center.nextTrackCommand),
            (.previousTrack, center.previousTrackCommand), (.seekForward, center.seekForwardCommand), (.seekBackward, center.seekBackwardCommand)]
        for (name, command) in commands {
            // 被动诊断不改变命令启用状态；显式实验另行取得播放器归属。
            let target = command.addTarget { [weak self] event in
                let seeking = (event as? MPSeekCommandEvent).map { $0.type == .beginSeeking }
                let timestamp = event.timestamp
                let handle: () -> MPRemoteCommandHandlerStatus = {
                    guard let self, self.started else { return .noActionableNowPlayingItem }
                    self.record(self.trace.command(name, seekBeginning: seeking, timestamp: timestamp,
                        learning: InstrumentButtonLearning.shared.isLearning, testMode: self.testEnabled))
                    self.snapshot(reason: "媒体命令回调")
                    let result = self.handleTestCommand(name)
                    self.record("[媒体命令处理结果] 测试模式=\(self.testEnabled) 命令=\(name.rawValue) status=\(result.rawValue)")
                    return result
                }
                if Thread.isMainThread { return handle() }
                return DispatchQueue.main.sync(execute: handle)
            }
            commandTargets.append((command, target))
        }
        for (notification, label) in [(AVAudioSession.routeChangeNotification, "音频路由变化"),
                                       (UIApplication.didBecomeActiveNotification, "恢复前台"),
                                       (UIApplication.didEnterBackgroundNotification, "进入后台")] {
            observers.append(NotificationCenter.default.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.started else { return }; self.snapshot(reason: label)
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.started else { return }; self.observeVolume(); self.stopTest(); self.snapshot(reason: "媒体服务重置")
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.testEnabled else { return }
            self.record("[媒体按键实验] 音频中断 type=\((note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.intValue ?? -1)；不自动抢回播放，必要时关闭后重新开启测试。")
            self.publishTestState()
        })
        record("媒体诊断已启用：音量 KVO、路由和本 App 媒体命令回调；测试模式关闭时不请求播放器归属、不改变音量/路由、不启用被禁用的命令。其他音乐 App 的媒体指令未必投递到这里。")
        snapshot(reason: "启动")
    }
    /// 独立于 CarPlay 和仪表；打开后以非混音会话播放静音，尝试成为系统当前播放器。
    func setTestEnabled(_ enabled: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard enabled != testEnabled else { return }
        if !enabled { stopTest(); return }
        do {
            try PlaybackAudioSession.shared.acquire(testToken, owner: .mediaButtonTest)
            testAcquired = true
            let player = try AVAudioPlayer(data: SilentAudioWave.make())
            player.numberOfLoops = -1
            guard player.play() else { throw ConfigurationError("测试播放器未能启动") }
            testPlayer = player; testEnabled = true; testTrack = 1
            savedCommandStates = commandTargets.map { ($0.0, $0.0.isEnabled) }
            for (command, _) in savedCommandStates { command.isEnabled = true }
            publishTestState()
            record("[媒体按键实验] 已开启：独占媒体会话、静音测试播放、Now Playing 已发布；可能暂停其它音乐。无需 CarPlay/仪表，尚不映射按键学习或 CarPlay 操作。")
        } catch {
            record("[媒体按键实验] 启动失败：\(error.localizedDescription)；请关闭后重新开启测试开关。")
            stopTest()
        }
    }
    private func publishTestState() {
        guard testEnabled else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "媒体按键测试 · 测试轨道 \(testTrack)",
            MPMediaItemPropertyArtist: "仪表投屏",
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: testPlayer?.isPlaying == true ? 1.0 : 0.0]
        record("[媒体按键实验] 测试轨道=\(testTrack) 播放=\(testPlayer?.isPlaying == true) app=\(UIApplication.shared.applicationState.rawValue)")
    }
    private func handleTestCommand(_ command: MediaControlTrace.Command) -> MPRemoteCommandHandlerStatus {
        guard testEnabled, let player = testPlayer else { return .noActionableNowPlayingItem }
        switch command {
        case .play:
            guard player.play() else { return .commandFailed }
        case .pause: player.pause()
        case .togglePlayPause:
            if player.isPlaying { player.pause() }
            else if !player.play() { return .commandFailed }
        case .stop: player.stop(); player.currentTime = 0
        case .nextTrack: testTrack += 1; player.currentTime = 0
        case .previousTrack: testTrack = max(1, testTrack - 1); player.currentTime = 0
        case .seekForward, .seekBackward:
            // 一秒循环静音无可寻址内容，仅保留 begin/end 诊断，不伪造执行成功。
            return .commandFailed
        }
        publishTestState()
        return .success
    }
    private func stopTest() {
        let wasEnabled = testEnabled
        testEnabled = false
        testPlayer?.stop(); testPlayer = nil
        if wasEnabled { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        for (command, enabled) in savedCommandStates { command.isEnabled = enabled }
        savedCommandStates = []
        if testAcquired {
            do { try PlaybackAudioSession.shared.release(testToken); testAcquired = false }
            catch { record("[媒体按键实验] 音频会话释放失败：\(error.localizedDescription)") }
        }
        if wasEnabled { record("[媒体按键实验] 已关闭：清除测试元数据、恢复命令配置并释放测试会话；不会自动恢复其它音乐。") }
    }
    private func observeVolume() {
        volumeObserver?.invalidate()
        volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .old, .new]) { [weak self] _, change in
            let old = change.oldValue, new = change.newValue
            let uptime = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                guard let self, self.started, let new,
                      let message = self.trace.volume(old: old, new: new, learning: InstrumentButtonLearning.shared.isLearning) else { return }
                self.record(message + " 源uptime=\(uptime)")
                self.snapshot(reason: "音量观测回调")
            }
        }
    }
    private func record(_ message: String) { RuntimeDiagnostics.shared.record(message) }
    private func snapshot(reason: String) {
        let session = AVAudioSession.sharedInstance()
        // 仅记录端口类型，不写设备名称、蓝牙地址、歌曲标题或其他应用的信息。
        let routes = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        let bluetooth = session.currentRoute.outputs.contains { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }
        record("媒体诊断快照：\(reason) app=\(UIApplication.shared.applicationState.rawValue) 输出类型=[\(routes)] 蓝牙音频路由=\(bluetooth) category=\(session.category.rawValue) 音量变化=\(trace.volumeChanges) 媒体事件=\(trace.mediaEvents)；路由不代表 HID 状态，回调快照不证明事件来源。")
    }
    var diagnosticSummary: String { "媒体诊断 音量变化=\(trace.volumeChanges) 媒体事件=\(trace.mediaEvents) 测试模式=\(testEnabled) 测试播放=\(testPlayer?.isPlaying == true)" }
    func stop() {
        stopTest()
        started = false
        volumeObserver?.invalidate(); volumeObserver = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
        // 只移除本类注册的目标，保留其它模块的媒体处理。
        for (command, target) in commandTargets { command.removeTarget(target) }
        commandTargets = []
    }
    deinit { stop() }
}
