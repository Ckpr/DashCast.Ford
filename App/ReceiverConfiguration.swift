import Foundation
import Darwin

struct ReceiverConfiguration {
    var name = "MotoCar"
    static let discoveryType = "_tds-carkit._tcp."
    var address: String
    var ssid: String
    var password: String
    var port: UInt16 = 7000
    var width = InstrumentVideoProfile.width
    var height = InstrumentVideoProfile.height
    var wifiChannel: UInt8 = 36
    var squareCarPlay = false
    /// [HOTSPOT-FIX] 手机开个人热点（车机连手机）时，iOS 无法作为 STA 再关联设置里的车机热点，
    /// 会话请求若携带 WiFi group 会导致 iOS 卡在关联阶段、始终不回连 address:port。
    /// 该模式下只传本机地址，让 CarPlay daemon 直接回连本机 bridge 地址。
    var skipWiFiAssociation = false
    // 本机模式只接收视频，音乐仍由 iPhone 输出；不声明虚拟 CarPlay 音频接收能力。
    var audioEnabled = false
    var rightHandDrive = false
    let deviceID: String

    static func localIPv4Addresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result: [String] = []
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: host)
                if String(cString: entry.pointee.ifa_name) == "en0" { result.insert(value, at: 0) }
                else { result.append(value) }
            }
        }
        return result
    }
    /// [HOTSPOT-FIX-v5] 本机 CarPlay 会话的可回连地址。
    /// 真机日志证据：iOS CarPlay daemon 只回连"本机 WiFi 客户端(en0)地址"——
    ///   en0 192.168.100.52 / 192.168.43.71 → 50ms 内 incoming control connection（成功）
    ///   bridge 172.20.10.1 / cellular 10.134.6.40 / loopback 127.0.0.1 → 无回连，45s 超时
    /// v4 单独验证了"127.0.0.1 + 省略 WiFi 组"失败；但"bridge + 省略 WiFi 组"这一组合
    /// 尚未单独验证（10-16 日志中 bridge 携带了 WiFi 组）。v5 加入该组合作为手机开热点场景的尝试。
    /// 返回 (地址, 是否携带 WiFi 关联组, 场景说明)。
    static func carPlaySessionAddress() -> (address: String, needsWiFiAssociation: Bool, scenario: String) {
        // 档 1：手机连着任意 WiFi（车机热点或路由器）——历史唯一验证成功的路径。
        if let en0 = localIPv4Address(on: "en0") { return (en0, true, "en0 WiFi 客户端地址，携带 WiFi 关联组") }
        // 档 2：手机开个人热点、车机连手机——bridge 地址 + 省略 WiFi 组（v5 新验证组合）。
        if let bridge = personalHotspotAddress() { return (bridge, false, "个人热点 bridge 地址，省略 WiFi 关联组（手机开热点场景）") }
        // 档 3：完全无 WiFi 网络——回环地址兜底（v4 已验证 iOS 不回连，仅保留避免崩溃）。
        return ("127.0.0.1", false, "本机回环地址，省略 WiFi 关联组（无 Wi-Fi 兜底）")
    }
    /// 仅返回指定接口的 IPv4，排除 loopback/link-local；不读取 bridge 或 cellular 地址。
    private static func localIPv4Address(on interface: String) -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            guard String(cString: entry.pointee.ifa_name) == interface,
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: host)
                if !value.hasPrefix("169.254"), !value.hasPrefix("127.") { return value }
            }
        }
        return nil
    }
    /// Personal Hotspot exposes an active bridge interface; never infer it from
    /// a cellular address or a hard-coded 172.20.10.x subnet.
    static func personalHotspotAddress() -> String? {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return nil
        #else
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            guard String(cString: entry.pointee.ifa_name).hasPrefix("bridge"),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
        #endif
    }
    static func persistentDeviceID() -> String {
        if let existing = UserDefaults.standard.string(forKey: "receiverDeviceID") { return existing }
        var random = [UInt8](repeating: 0, count: 6)
        _ = SecRandomCopyBytes(kSecRandomDefault, random.count, &random)
        random[0] = (random[0] | 2) & 0xfe
        let value = random.map { String(format: "%02X", $0) }.joined(separator: ":")
        UserDefaults.standard.set(value, forKey: "receiverDeviceID")
        return value
    }
    func validate(requiresLocalAddress: Bool = true, requiresWiFiCredentials: Bool = true) throws {
        var parsed = in_addr()
        guard inet_pton(AF_INET, address, &parsed) == 1 else {
            throw ConfigurationError("请选择具有有效 IPv4 地址的接收端。")
        }
        // [HOTSPOT-FIX] 回环地址是本机 CarPlay 的合法会话地址（手机开热点、无 en0 时使用），
        // localIPv4Addresses() 刻意排除 loopback，这里显式放行。
        let isLoopback = address == "127.0.0.1"
        if requiresLocalAddress && !isLoopback && !Self.localIPv4Addresses().contains(address) {
            throw ConfigurationError("请选择本机网络连接的 IP 地址。")
        }
        guard requiresWiFiCredentials else { return }
        guard !ssid.isEmpty, ssid.utf8.count <= 32 else { throw ConfigurationError(ssid.isEmpty ? "请先输入 Wi-Fi 名称，再启动连接。" : "Wi-Fi 名称不能超过 32 个 UTF-8 字节。") }
        guard password.isEmpty || (8...63).contains(password.utf8.count) else {
            throw ConfigurationError("Wi-Fi 密码应为 8 至 63 个字节；开放网络无需密码。")
        }
    }
}
import Security

struct ConfigurationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
