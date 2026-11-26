import Foundation

@main
enum InstrumentWiFiWaiterSmoke {
    static func main() {
        let waiter = InstrumentWiFiWaiter(host: "192.0.2.1", timeout: 0)
        var results: [Bool] = []
        waiter.start { results.append($0) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        precondition(results == [false], "timeout must complete once without connecting")
        waiter.start { _ in fatalError("cancelled request completed") }
        waiter.cancel()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        waiter.start { _ in fatalError("superseded request completed") }
        waiter.start { results.append($0) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        precondition(results == [false, false], "replacement request must own completion")
        print("PASS: Wi-Fi wait timeout, cancellation and superseded callback isolation")
    }
}
