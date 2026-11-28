import Foundation

/// 仅保存物理按键的时间状态；不接收输入字符，也不生成学习绑定或控制指令。
public struct PhysicalPressTrace {
    public enum Phase: String { case began, changed, ended, cancelled }
    private struct Entry { let began: TimeInterval }
    private var active: [AnyHashable: Entry] = [:]
    public init() {}
    public var activeCount: Int { active.count }
    /// 重复按下不重置起点；缺失按下事件或时间回退时，不伪造持续时间。
    public mutating func record(id: AnyHashable, phase: Phase, timestamp: TimeInterval,
                                keyCode: Int?, pressType: Int, modifiers: UInt, learning: Bool) -> String {
        let isNew = phase == .began && active[id] == nil
        if isNew, timestamp.isFinite {
            if active.count >= 64 { active.removeAll() }
            active[id] = Entry(began: timestamp)
        }
        let began = active[id]?.began
        let duration: String
        if let began, timestamp.isFinite, timestamp >= began {
            duration = String(format: "%.0fms", locale: Locale(identifier: "en_US_POSIX"), (timestamp - began) * 1000)
        } else { duration = "未知（缺少按下或时间异常）" }
        if phase == .ended || phase == .cancelled { active.removeValue(forKey: id) }
        let phaseName: String
        switch phase {
        case .began: phaseName = isNew ? "按下" : "重复按下"
        case .changed: phaseName = "变化"
        case .ended: phaseName = "松开"
        case .cancelled: phaseName = "取消"
        }
        let code = keyCode.map { String(format: "%d(0x%04X)", $0, $0) } ?? "无键码"
        return "系统物理按键：阶段=\(phaseName) keyCode=\(code) pressType=\(pressType) modifiers=\(modifiers) 持续=\(duration) 学习窗口=\(learning)；仅诊断，未映射执行。"
    }
    @discardableResult
    public mutating func reset() -> Int {
        let count = active.count; active.removeAll(); return count
    }
}
