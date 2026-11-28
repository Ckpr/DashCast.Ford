import Foundation

@main
enum InstrumentButtonLearningSmoke {
    static func main() {
        let input = InstrumentButtonEvent(code: 4357, type: 4)!
        let hub = InstrumentButtonLearning.shared
        precondition(!hub.isLearning)
        let settings = UUID(), old = UUID(), current = UUID()
        precondition(!hub.consume(input))
        hub.suspendActions(owner: settings)
        precondition(hub.consume(input), "settings must suppress normal navigation")
        var captured = 0
        hub.begin(owner: old) { _ in fatalError("superseded learning callback") }
        hub.begin(owner: current) { event in precondition(event == input); captured += 1 }
        precondition(hub.isLearning)
        hub.end(owner: old)
        precondition(hub.isLearning)
        precondition(hub.consume(input) && captured == 1, "stale timeout ended a newer learning window")
        hub.end(owner: current)
        precondition(!hub.isLearning)
        precondition(hub.consume(input) && captured == 1, "finished learning must not route actions while settings is open")
        hub.resumeActions(owner: settings)
        precondition(!hub.consume(input))
        print("PASS: learning captures without navigation, settings suppression and stale cancellation isolation")
    }
}
