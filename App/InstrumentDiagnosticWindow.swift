import UIKit

/// 在应用窗口观察系统投递的物理按键，始终继续分发事件，不接管媒体播放或电话控制。
final class InstrumentDiagnosticWindow: UIWindow {
    private var pressTrace = PhysicalPressTrace()
    override func sendEvent(_ event: UIEvent) {
        if let presses = event as? UIPressesEvent {
            if containsTextInput(view: self) {
                // 不记录输入字符、键码或输入长度，避免泄露 Wi-Fi 密码等文本内容。
                pressTrace.reset()
            } else {
                for press in presses.allPresses {
                    let phase: PhysicalPressTrace.Phase
                    switch press.phase {
                    case .began: phase = .began
                    case .changed: phase = .changed
                    case .ended: phase = .ended
                    case .cancelled: phase = .cancelled
                    case .stationary: continue
                    @unknown default: continue
                    }
                    let message = pressTrace.record(id: AnyHashable(ObjectIdentifier(press)), phase: phase,
                        timestamp: press.timestamp, keyCode: press.key.map { Int($0.keyCode.rawValue) },
                        pressType: press.type.rawValue, modifiers: UInt(bitPattern: press.key?.modifierFlags.rawValue ?? 0),
                        learning: InstrumentButtonLearning.shared.isLearning)
                    RuntimeDiagnostics.shared.record(message)
                }
            }
        }
        if event.type == .remoteControl {
            RuntimeDiagnostics.shared.record("媒体诊断：窗口收到系统 remoteControl 事件 subtype=\(event.subtype.rawValue) uptime=\(event.timestamp) 学习窗口=\(InstrumentButtonLearning.shared.isLearning)；仅记录，继续系统分发，来源未知。")
        }
        super.sendEvent(event)
    }
    /// 递归检查文本输入焦点，不读取文本、字符、密码或设备名称。
    private func containsTextInput(view: UIView) -> Bool {
        if view.isFirstResponder && view is UIKeyInput { return true }
        return view.subviews.contains { containsTextInput(view: $0) }
    }
    func resetPhysicalPressDiagnostics() {
        let count = pressTrace.reset()
        if count > 0 {
            RuntimeDiagnostics.shared.record("系统物理按键：窗口离开活动状态，清理 \(count) 个未结束按压；不推测松开或长按。")
        }
    }
}
