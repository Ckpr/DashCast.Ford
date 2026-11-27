import Foundation

/// 以原始键码和 SDK 手势类型标识一次输入，短按与长按互不混用。
public struct InstrumentButtonEvent: Codable, Equatable, Hashable {
    public let code: Int32
    public let type: Int32
    public init?(code: Int32, type: Int32) {
        guard code > 0, type == 2 || type == 4 else { return nil }
        self.code = code; self.type = type
    }
    public var title: String {
        let names: [Int32: String] = [4357: "上", 4358: "下", 4355: "左", 4356: "右", 4359: "确认", 4224: "返回"]
        return "\(names[code] ?? "键码 \(code)") · \(type == 4 ? "长按" : "短按")"
    }
}

public enum InstrumentButtonAction: String, CaseIterable, Codable {
    case up, down, left, right, confirm, back
    case playPause, nextTrack, previousTrack, volumeUp, volumeDown, mute, siri, phoneToggle, endCall
    public var isCallAction: Bool { self == .phoneToggle || self == .endCall }
    public var title: String {
        switch self {
        case .up: return "上"
        case .down: return "下"
        case .left: return "左"
        case .right: return "右"
        case .confirm: return "确认"
        case .back: return "返回"
        case .playPause: return "播放／暂停"
        case .nextTrack: return "下一曲"
        case .previousTrack: return "上一曲"
        case .volumeUp: return "音量＋"
        case .volumeDown: return "音量－"
        case .mute: return "静音"
        case .siri: return "Siri"
        case .phoneToggle: return "接听"
        case .endCall: return "挂断"
        }
    }
}

/// 仅保留系统通话阶段，不保存电话号码、联系人或通话标识。
public struct InstrumentCallContext: Equatable {
    public let hasIncomingCall: Bool
    public let hasOngoingCall: Bool
    public init(hasIncomingCall: Bool = false, hasOngoingCall: Bool = false) {
        self.hasIncomingCall = hasIncomingCall
        self.hasOngoingCall = hasOngoingCall
    }
    public static let idle = InstrumentCallContext()
}

/// 普通功能不能共用同一输入；接听和挂断可与普通功能或彼此共用。
public struct InstrumentButtonBindings: Equatable {
    private var values: [String: InstrumentButtonEvent] = [:]
    public init() {}
    public init(data: Data?) {
        guard let data, let decoded = try? JSONDecoder().decode([String: InstrumentButtonEvent].self, from: data) else { return }
        var seenNormal = Set<InstrumentButtonEvent>()
        for action in InstrumentButtonAction.allCases {
            guard let event = decoded[action.rawValue], InstrumentButtonEvent(code: event.code, type: event.type) != nil else { continue }
            if action.isCallAction || seenNormal.insert(event).inserted { values[action.rawValue] = event }
        }
    }
    public var data: Data { (try? JSONEncoder().encode(values)) ?? Data("{}".utf8) }
    public func event(for action: InstrumentButtonAction) -> InstrumentButtonEvent? { values[action.rawValue] }
    /// 每个输入只选择一个动作：来电接听优先，其次通话挂断，否则回落到普通功能。
    public func action(for event: InstrumentButtonEvent, callContext: InstrumentCallContext = .idle) -> InstrumentButtonAction? {
        if callContext.hasIncomingCall, values[InstrumentButtonAction.phoneToggle.rawValue] == event { return .phoneToggle }
        if callContext.hasOngoingCall, values[InstrumentButtonAction.endCall.rawValue] == event { return .endCall }
        return InstrumentButtonAction.allCases.first { !$0.isCallAction && values[$0.rawValue] == event }
    }
    /// 返回占用该输入的其它普通功能；通话功能不参与普通功能的冲突检查。
    public func conflictingAction(for event: InstrumentButtonEvent, as action: InstrumentButtonAction) -> InstrumentButtonAction? {
        guard !action.isCallAction else { return nil }
        return InstrumentButtonAction.allCases.first { !$0.isCallAction && $0 != action && values[$0.rawValue] == event }
    }
    /// 有冲突时返回冲突功能并保留所有原绑定，无冲突时保存并返回 nil。
    @discardableResult
    public mutating func learn(_ event: InstrumentButtonEvent, as action: InstrumentButtonAction) -> InstrumentButtonAction? {
        if let conflict = conflictingAction(for: event, as: action) { return conflict }
        values[action.rawValue] = event
        return nil
    }
    public mutating func clear(_ action: InstrumentButtonAction) { values.removeValue(forKey: action.rawValue) }
}

/// 标准多轴控制器：选择键、AC Back、X/Y 与相对滚轮，不依赖屏幕坐标。
public enum CarPlayNavigationControl {
    public static let hidID = "2a2a2a2d"
    public static let descriptor = Data([
        0x05,0x01,0x09,0x08,0xa1,0x01,
        0x15,0x00,0x25,0x01,0x75,0x01,0x95,0x01,
        0x05,0x09,0x09,0x01,0x81,0x02,
        0x05,0x0c,0x0a,0x24,0x02,0x81,0x02,
        0x95,0x06,0x81,0x03,
        0x05,0x01,0x15,0x81,0x25,0x7f,0x75,0x08,0x95,0x02,0x09,0x30,0x09,0x31,0x81,0x02,
        0x95,0x01,0x09,0x38,0x81,0x06,0xc0])
    public static let release = Data([0, 0, 0, 0])
    public static func report(_ action: InstrumentButtonAction) -> Data? {
        switch action {
        case .up: return Data([0, 0, 0, 255])
        case .down: return Data([0, 0, 0, 1])
        case .left: return Data([0, 129, 0, 0])
        case .right: return Data([0, 127, 0, 0])
        case .confirm: return Data([1, 0, 0, 0])
        case .back: return Data([2, 0, 0, 0])
        default: return nil
        }
    }
}

/// 使用标准 Consumer Control 和 Telephony HID，不模拟触屏坐标；通话动作由上层按系统通话状态筛选。
public enum CarPlayButtonControl {
    public static let phoneHID = "2a2a2a2e"
    /// bit0 保留已验证的 Hook Switch 接听；bit1 为独立 Drop 挂断，不用 Hook Switch 切换通话。
    public static let phoneDescriptor = Data([0x05,0x0b,0x09,0x01,0xa1,0x01,
        0x09,0x20,0x15,0x00,0x25,0x01,0x75,0x01,0x95,0x01,0x81,0x06,
        0x09,0x26,0x81,0x02,0x75,0x06,0x95,0x01,0x81,0x03,0xc0])

    public static func report(_ action: InstrumentButtonAction) -> (id: String, press: Data, release: Data)? {
        let usage: UInt8
        switch action {
        case .playPause: usage = 0xcd
        case .nextTrack: usage = 0xb5
        case .previousTrack: usage = 0xb6
        case .volumeUp, .volumeDown, .mute, .siri: return nil
        case .phoneToggle: return (phoneHID, Data([1]), Data([0]))
        case .endCall: return (phoneHID, Data([2]), Data([0]))
        default:
            guard let navigation = CarPlayNavigationControl.report(action) else { return nil }
            return (CarPlayNavigationControl.hidID, navigation, CarPlayNavigationControl.release)
        }
        return ("2a2a2a2c", Data([usage]), Data([0]))
    }
}
