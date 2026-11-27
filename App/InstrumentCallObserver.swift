import Foundation
#if os(iOS) && !targetEnvironment(macCatalyst)
import CallKit

/// 读取实时通话列表并记录阶段变化；按键处理时重新采样，避免使用旧状态缓存。
final class InstrumentCallObserver: NSObject, CXCallObserverDelegate {
    private let observer = CXCallObserver()
    private var lastContext: InstrumentCallContext?

    override init() {
        super.init()
        observer.setDelegate(self, queue: .main)
        recordContext()
    }

    var context: InstrumentCallContext {
        let active = observer.calls.filter { !$0.hasEnded }
        return InstrumentCallContext(
            hasIncomingCall: active.contains { !$0.isOutgoing && !$0.hasConnected && !$0.isOnHold },
            hasOngoingCall: active.contains { $0.hasConnected || $0.isOutgoing || $0.isOnHold })
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        recordContext()
    }

    private func recordContext() {
        let value = context
        guard value != lastContext else { return }
        lastContext = value
        RuntimeDiagnostics.shared.record("通话状态：待接听=\(value.hasIncomingCall)，拨号或通话中=\(value.hasOngoingCall)")
    }
}
#else
/// 不支持系统电话的开发平台只执行普通按键功能。
final class InstrumentCallObserver {
    var context: InstrumentCallContext { .idle }
}
#endif
