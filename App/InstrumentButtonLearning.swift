import Foundation

/// 主线程独占的学习窗口，学习时消费输入，避免同时操作 CarPlay。
final class InstrumentButtonLearning {
    static let shared = InstrumentButtonLearning()
    private var owner: UUID?
    private var handler: ((InstrumentButtonEvent) -> Void)?
    private var settingsOwners = Set<UUID>()
    var isLearning: Bool { owner != nil && handler != nil }
    func suspendActions(owner: UUID) { settingsOwners.insert(owner) }
    func resumeActions(owner: UUID) { settingsOwners.remove(owner) }
    func begin(owner: UUID, handler: @escaping (InstrumentButtonEvent) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        self.owner = owner; self.handler = handler
    }
    func end(owner: UUID) {
        dispatchPrecondition(condition: .onQueue(.main))
        if self.owner == owner { self.owner = nil; handler = nil }
    }
    func consume(_ event: InstrumentButtonEvent) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let handler else { return !settingsOwners.isEmpty }
        handler(event); return true
    }
}
