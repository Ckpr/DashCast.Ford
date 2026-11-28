import XCTest
@testable import TDSCarKitCore

final class PhysicalPressTraceTests: XCTestCase {
    func testDurationPreservesInitialDownThroughRepeats() {
        var trace = PhysicalPressTrace()
        let down = trace.record(id: 1, phase: .began, timestamp: 10, keyCode: 82, pressType: 0, modifiers: 0, learning: true)
        XCTAssertTrue(down.contains("阶段=按下") && down.contains("keyCode=82(0x0052)") && down.contains("学习窗口=true"))
        let repeatDown = trace.record(id: 1, phase: .began, timestamp: 10.4, keyCode: 82, pressType: 0, modifiers: 0, learning: true)
        XCTAssertTrue(repeatDown.contains("重复按下") && repeatDown.contains("持续=400ms"))
        let up = trace.record(id: 1, phase: .ended, timestamp: 11.25, keyCode: 82, pressType: 0, modifiers: 0, learning: false)
        XCTAssertTrue(up.contains("阶段=松开") && up.contains("持续=1250ms") && up.contains("学习窗口=false"))
        XCTAssertEqual(trace.activeCount, 0)
    }
    func testSimultaneousPressesAndCancellationAreIndependent() {
        var trace = PhysicalPressTrace()
        _ = trace.record(id: 1, phase: .began, timestamp: 10, keyCode: 80, pressType: 0, modifiers: 0, learning: false)
        _ = trace.record(id: 2, phase: .began, timestamp: 11, keyCode: 79, pressType: 0, modifiers: 0, learning: false)
        let cancel = trace.record(id: 1, phase: .cancelled, timestamp: 12, keyCode: nil, pressType: 2, modifiers: 0, learning: false)
        XCTAssertTrue(cancel.contains("阶段=取消") && cancel.contains("持续=2000ms") && cancel.contains("无键码"))
        XCTAssertEqual(trace.activeCount, 1)
        let up = trace.record(id: 2, phase: .ended, timestamp: 12, keyCode: 79, pressType: 0, modifiers: 0, learning: false)
        XCTAssertTrue(up.contains("持续=1000ms"))
    }
    func testMissingDownInvalidClockAndResetDoNotInventDuration() {
        var trace = PhysicalPressTrace()
        let orphan = trace.record(id: 1, phase: .ended, timestamp: 10, keyCode: 40, pressType: 0, modifiers: 0, learning: false)
        XCTAssertTrue(orphan.contains("未知"))
        _ = trace.record(id: 1, phase: .began, timestamp: 20, keyCode: 40, pressType: 0, modifiers: 0, learning: false)
        let backwards = trace.record(id: 1, phase: .changed, timestamp: 19, keyCode: 40, pressType: 0, modifiers: 0, learning: false)
        XCTAssertTrue(backwards.contains("未知"))
        XCTAssertEqual(trace.reset(), 1)
        XCTAssertEqual(trace.activeCount, 0)
        let invalid = trace.record(id: 1, phase: .began, timestamp: .nan, keyCode: 40, pressType: 0, modifiers: 0, learning: false)
        XCTAssertTrue(invalid.contains("未知")); XCTAssertEqual(trace.activeCount, 0)
    }
    func testIncompletePressStorageIsBounded() {
        var trace = PhysicalPressTrace()
        for id in 0..<1000 {
            _ = trace.record(id: id, phase: .began, timestamp: Double(id), keyCode: nil, pressType: 0, modifiers: 0, learning: false)
            XCTAssertLessThanOrEqual(trace.activeCount, 64)
        }
    }
}
