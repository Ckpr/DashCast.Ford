import Foundation

/// 手动连接、设置和扫码共用的配置；密码单独保存到钥匙串。
struct InstrumentSettings: Equatable {
    enum Resolution: String, CaseIterable {
        case hd = "1280x720"
        case wide = "1024x600"
        case wvga = "800x480"
        case wideInstrument = "800x400"
        case vga = "640x480"

        var dimensions: (width: Int, height: Int) {
            switch self {
            case .hd: return (1280, 720)
            case .wide: return (1024, 600)
            case .wvga: return (800, 480)
            case .wideInstrument: return (800, 400)
            case .vga: return (640, 480)
            }
        }
        var title: String { "\(dimensions.width) × \(dimensions.height)" }
    }
    var ssid: String
    var password: String
    var host: String
    var keepBackground: Bool
    var liveActivityKeepAlive: Bool = false
    var silentAudioKeepAlive: Bool = true
    var autoConnectInstrument: Bool = false
    var autoStartCarPlay: Bool = false
    var wifiChannel: UInt8 = 36
    var squareCarPlay: Bool = false
    var discoverInstrument: Bool = false
    var instrumentName: String = ""
    var buttonBindings = InstrumentButtonBindings()
    var rightHandDrive: Bool = false
    var resolution: Resolution = .hd
    var passwordIsKnown: Bool

    static func load() throws -> InstrumentSettings {
        var value = preferences()
        let password = try WiFiCredentials.password(for: value.ssid)
        value.password = password ?? ""; value.passwordIsKnown = password != nil
        return value
    }
    static func preferences() -> InstrumentSettings {
        let defaults = UserDefaults.standard
        let ssid = defaults.string(forKey: "wifiSSID") ?? ""
        return InstrumentSettings(ssid: ssid, password: "", host: defaults.string(forKey: "easyConnHost") ?? "",
            keepBackground: defaults.bool(forKey: "keepLocalConnectionInBackground"),
            liveActivityKeepAlive: defaults.bool(forKey: "liveActivityBLEKeepAlive"),
            silentAudioKeepAlive: defaults.object(forKey: "silentAudioKeepAlive") as? Bool ?? true,
            autoConnectInstrument: defaults.bool(forKey: "autoConnectInstrument"),
            autoStartCarPlay: defaults.bool(forKey: "autoStartCarPlay"),
            wifiChannel: UInt8(exactly: defaults.integer(forKey: "wifiChannel")).flatMap { (1...196).contains($0) ? $0 : nil } ?? 36,
            squareCarPlay: defaults.bool(forKey: "squareCarPlay"),
            discoverInstrument: defaults.bool(forKey: "discoverInstrument"),
            instrumentName: defaults.string(forKey: "instrumentName") ?? "",
            buttonBindings: InstrumentButtonBindings(data: defaults.data(forKey: "instrumentButtonBindings")),
            rightHandDrive: defaults.object(forKey: "rightHandDrive") as? Bool ?? false,
            resolution: Resolution(rawValue: defaults.string(forKey: "carPlayResolution") ?? "") ?? .hd,
            passwordIsKnown: false)
    }
    static var empty: InstrumentSettings {
        InstrumentSettings(ssid: "", password: "", host: "", keepBackground: false, passwordIsKnown: false)
    }
    var canConnect: Bool {
        passwordIsKnown && (try? validated(requireInstrument: true)) != nil
    }
    func validated(requireInstrument: Bool) throws -> InstrumentSettings {
        var value = self
        value.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.host.isEmpty { value.host = try EasyConnInvitation.ipv4(value.host) }
        if !ssid.isEmpty {
            _ = try AccessoryMessages.WiFi(ssid: ssid, password: password, channel: wifiChannel)
        } else if !password.isEmpty || requireInstrument {
            throw ConfigurationError("请输入 Wi-Fi 名称。")
        }
        if requireInstrument && value.host.isEmpty && !discoverInstrument { throw ConfigurationError("请输入仪表的 IPv4 地址。") }
        guard (1...196).contains(wifiChannel) else { throw ConfigurationError("Wi-Fi 信道必须在 1～196 之间。") }
        return value
    }
    @discardableResult
    func save(requireInstrument: Bool = false) throws -> InstrumentSettings {
        var value = try validated(requireInstrument: requireInstrument)
        // 先写钥匙串，失败时不发布不完整的网络配置。
        if !value.ssid.isEmpty {
            try WiFiCredentials.save(value.password, for: value.ssid)
            value.passwordIsKnown = true
        } else { value.passwordIsKnown = false }
        let defaults = UserDefaults.standard
        defaults.set(value.ssid, forKey: "wifiSSID")
        defaults.set(value.host, forKey: "easyConnHost")
        defaults.set(value.keepBackground, forKey: "keepLocalConnectionInBackground")
        defaults.set(value.liveActivityKeepAlive, forKey: "liveActivityBLEKeepAlive")
        defaults.set(value.silentAudioKeepAlive, forKey: "silentAudioKeepAlive")
        defaults.set(value.autoConnectInstrument, forKey: "autoConnectInstrument")
        defaults.set(value.autoStartCarPlay, forKey: "autoStartCarPlay")
        defaults.set(Int(value.wifiChannel), forKey: "wifiChannel")
        defaults.set(value.squareCarPlay, forKey: "squareCarPlay")
        defaults.set(value.discoverInstrument, forKey: "discoverInstrument")
        defaults.set(value.instrumentName, forKey: "instrumentName")
        defaults.set(value.buttonBindings.data, forKey: "instrumentButtonBindings")
        defaults.set(value.rightHandDrive, forKey: "rightHandDrive")
        defaults.set(value.resolution.rawValue, forKey: "carPlayResolution")
        return value
    }
    func applying(_ invitation: EasyConnInvitation) -> InstrumentSettings {
        var value = self
        value.ssid = invitation.ssid; value.password = invitation.password
        value.host = invitation.host; value.passwordIsKnown = true
        value.discoverInstrument = invitation.host.isEmpty; value.instrumentName = invitation.name
        return value
    }
    /// 选择任一保活方案即表示允许保留后台连接；并不保证系统持续调度。
    var allowsBackgroundConnection: Bool { keepBackground || liveActivityKeepAlive || silentAudioKeepAlive }
}
