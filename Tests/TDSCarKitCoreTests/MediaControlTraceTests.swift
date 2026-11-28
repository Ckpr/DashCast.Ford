import XCTest
@testable import TDSCarKitCore

final class MediaControlTraceTests: XCTestCase {
    func testVolumeBaselineDuplicatesAndLimits() {
        var trace = MediaControlTrace()
        XCTAssertNotNil(trace.volume(old: nil, new: 0.5, learning: false))
        XCTAssertEqual(trace.volumeChanges, 0)
        XCTAssertNil(trace.volume(old: 0.5, new: 0.5, learning: true))
        XCTAssertNil(trace.volume(old: 1, new: 1, learning: true))
        XCTAssertNil(trace.volume(old: 0, new: 0, learning: true))
        let up = trace.volume(old: 0.5, new: 0.5625, learning: true)
        XCTAssertTrue(up?.contains("增加") == true && up?.contains("学习窗口=true") == true)
        let down = trace.volume(old: 0.5, new: 0.4375, learning: false)
        XCTAssertTrue(down?.contains("减少") == true && down?.contains("来源可能") == true)
        XCTAssertEqual(trace.volumeChanges, 2)
    }
    func testInvalidVolumeCannotBecomeLearnedInput() {
        var trace = MediaControlTrace()
        for volume: Float in [-1, 2, .nan, .infinity] {
            XCTAssertNil(trace.volume(old: 0.5, new: volume, learning: true))
        }
        XCTAssertNil(trace.volume(old: .nan, new: 0.5, learning: true))
        XCTAssertEqual(trace.volumeChanges, 0)
    }
    func testMediaCommandLogsSemanticEventWithoutInventingPressDuration() {
        var trace = MediaControlTrace()
        let command = trace.command(.nextTrack, timestamp: 100, learning: true)
        XCTAssertTrue(command.contains("nextTrack") && command.contains("学习窗口=true"))
        XCTAssertTrue(command.contains("不能确认来自手把") && command.contains("未执行"))
        XCTAssertFalse(command.contains("长按"))
        XCTAssertTrue(trace.command(.seekBackward, seekBeginning: true, timestamp: 101, learning: false).contains("开始寻位"))
        XCTAssertTrue(trace.command(.seekBackward, seekBeginning: false, timestamp: .nan, learning: false).contains("结束寻位"))
        XCTAssertEqual(trace.mediaEvents, 3)
        let test = trace.command(.pause, timestamp: 102, learning: false, testMode: true)
        XCTAssertTrue(test.contains("测试播放器处理"))
        XCTAssertFalse(test.contains("未执行"))
        XCTAssertEqual(trace.mediaEvents, 4)
    }
}
