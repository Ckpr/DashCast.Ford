import Foundation

/// CarPlay 媒体 HID 和 iAP2 播放状态，不以音频流存活代替真实播放状态。
public enum CarPlayMusicControl {
    public static let hidID = "2a2a2a2c"
    /// Consumer Control 数组报告，单字节取值直接对应 Consumer Usage。
    public static let descriptor = Data([0x05,0x0c,0x09,0x01,0xa1,0x01,
        0x15,0x00,0x26,0xff,0x00,0x19,0x00,0x2a,0xff,0x00,
        0x75,0x08,0x95,0x01,0x81,0x00,0xc0])

    public enum Action: UInt8 { case play = 0xb0, pause = 0xb1, toggle = 0xcd }
    public enum Playback: UInt8 {
        case stopped = 0, playing = 1, paused = 2, seekingForward = 3, seekingBackward = 4
        public var isPlaying: Bool { self == .playing || self == .seekingForward || self == .seekingBackward }
        public var title: String { isPlaying ? "正在播放" : self == .paused ? "已暂停" : "已停止" }
        public var nextAction: Action { isPlaying ? .pause : .play }
    }

    public static func subscription() throws -> IAP2Message {
        let status = try IAP2Parameter(id: 0, value: Data()).encoded()
        return IAP2Message(id: 0x5000, parameters: [IAP2Parameter(id: 1, value: status)])
    }

    /// NowPlayingUpdate 为增量消息，缺少播放状态时不改变上次状态。
    public static func playback(in message: IAP2Message) throws -> Playback? {
        guard message.id == 0x5001 else { return nil }
        let groups = message.parameters.filter { $0.id == 1 }
        guard groups.count <= 1 else { throw ProtocolError.malformed("duplicate playback group") }
        guard let group = groups.first else { return nil }
        let statuses = try IAP2Parameter.parse(group.value).filter { $0.id == 0 }
        guard statuses.count <= 1 else { throw ProtocolError.malformed("duplicate playback status") }
        guard let status = statuses.first else { return nil }
        guard status.value.count == 1, let value = status.value.first else { throw ProtocolError.malformed("playback status length") }
        return Playback(rawValue: value)
    }
}
