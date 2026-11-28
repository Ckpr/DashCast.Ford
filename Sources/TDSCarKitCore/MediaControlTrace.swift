import Foundation

/// 为音量和媒体命令生成诊断记录；不推测硬件来源，不创建按键绑定。
public struct MediaControlTrace {
    public enum Command: String { case play, pause, togglePlayPause, stop, nextTrack, previousTrack, seekForward, seekBackward }
    public private(set) var volumeChanges = 0
    public private(set) var mediaEvents = 0
    public init() {}
    public mutating func volume(old: Float?, new: Float, learning: Bool) -> String? {
        guard new.isFinite, (0...1).contains(new) else { return nil }
        if let old {
            guard old.isFinite, (0...1).contains(old), abs(new - old) >= 0.0001 else { return nil }
            volumeChanges += 1
            let values = String(format: "%.4f → %.4f", locale: Locale(identifier: "en_US_POSIX"), old, new)
            return "媒体诊断：音量变化 \(values) 方向=\(new > old ? "增加" : "减少") 次数=\(volumeChanges) 学习窗口=\(learning)；来源可能为手机/蓝牙/滑块/App，非原始按键，未映射执行。"
        }
        return String(format: "媒体诊断：初始音量=%.4f；音量变化不提供原始键码或按压时长。", locale: Locale(identifier: "en_US_POSIX"), new)
    }
    public mutating func command(_ command: Command, seekBeginning: Bool? = nil, timestamp: TimeInterval, learning: Bool, testMode: Bool = false) -> String {
        mediaEvents += 1
        let seek = seekBeginning.map { $0 ? " 开始寻位" : "结束寻位" } ?? ""
        let time = timestamp.isFinite && timestamp >= 0 ? String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), timestamp) : "未知"
        let handling = testMode ? "测试模式：由测试播放器处理，结果另行记录。" : "未执行，返回无可操作媒体项。"
        return "媒体诊断：系统媒体命令=\(command.rawValue)\(seek) 源uptime=\(time) 次数=\(mediaEvents) 学习窗口=\(learning)；仅表示本 App 收到语义命令，不能确认来自手把；\(handling)"
    }
}
