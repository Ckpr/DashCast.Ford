import XCTest
@testable import TDSCarKitCore

final class InstrumentButtonBindingsTests: XCTestCase {
    func testMediaVoiceAndPhoneReportsUseTheirDeclaredHIDDevices() {
        let usages: [(InstrumentButtonAction, UInt8)] = [(.playPause,0xcd),(.nextTrack,0xb5),(.previousTrack,0xb6)]
        for (action, usage) in usages {
            let report = CarPlayButtonControl.report(action)
            XCTAssertEqual(report?.id, CarPlayMusicControl.hidID)
            XCTAssertEqual(report?.press, Data([usage])); XCTAssertEqual(report?.release, Data([0]))
            XCTAssertNil(CarPlayNavigationControl.report(action))
        }
        let phone = CarPlayButtonControl.report(.phoneToggle)
        XCTAssertEqual(phone?.id, CarPlayButtonControl.phoneHID)
        XCTAssertEqual(phone?.press, Data([1])); XCTAssertEqual(phone?.release, Data([0]))
        let hangup = CarPlayButtonControl.report(.endCall)
        XCTAssertEqual(hangup?.id, CarPlayButtonControl.phoneHID)
        XCTAssertEqual(hangup?.press, Data([2])); XCTAssertEqual(hangup?.release, Data([0]))
        XCTAssertTrue(CarPlayButtonControl.phoneDescriptor.range(of: Data([0x09,0x26,0x81,0x02])) != nil)
        // Relative, preferred Hook Switch toggles on the press edge; release does not undo it.
        XCTAssertTrue(CarPlayButtonControl.phoneDescriptor.range(of: Data([0x81,0x06])) != nil)
        for action in InstrumentButtonAction.allCases {
            if [.volumeUp, .volumeDown, .mute, .siri].contains(action) { XCTAssertNil(CarPlayButtonControl.report(action)) }
            else { XCTAssertNotNil(CarPlayButtonControl.report(action)) }
        }
    }
    func testLegacyPhoneBindingRemainsAnswerAndHangupLearnsIndependently() {
        let old = Data("{\"phoneToggle\":{\"code\":4359,\"type\":2}}".utf8)
        let answer = InstrumentButtonEvent(code: 4359, type: 2)!
        let hangup = InstrumentButtonEvent(code: 4359, type: 4)!
        var bindings = InstrumentButtonBindings(data: old)
        XCTAssertEqual(bindings.action(for: answer, callContext: .init(hasIncomingCall: true)), .phoneToggle)
        XCTAssertEqual(InstrumentButtonAction.phoneToggle.title, "接听")
        bindings.learn(hangup, as: .endCall)
        let restored = InstrumentButtonBindings(data: bindings.data)
        XCTAssertEqual(restored.action(for: answer, callContext: .init(hasIncomingCall: true)), .phoneToggle)
        XCTAssertEqual(restored.action(for: hangup, callContext: .init(hasOngoingCall: true)), .endCall)
    }
    func testNewActionsPersistAndPreserveExistingNavigationBindings() {
        var bindings = InstrumentButtonBindings()
        for (index, action) in InstrumentButtonAction.allCases.enumerated() {
            bindings.learn(InstrumentButtonEvent(code: Int32(5000 + index), type: index % 2 == 0 ? 2 : 4)!, as: action)
        }
        let restored = InstrumentButtonBindings(data: bindings.data)
        XCTAssertEqual(restored, bindings)
        for action in InstrumentButtonAction.allCases { XCTAssertNotNil(restored.event(for: action)) }
    }
    func testShortAndLongPressLearnIndependentlyAndSurviveReload() {
        let short = InstrumentButtonEvent(code: 4357, type: 2)!
        let long = InstrumentButtonEvent(code: 4357, type: 4)!
        var bindings = InstrumentButtonBindings()
        XCTAssertNil(bindings.action(for: short))
        bindings.learn(short, as: .up); bindings.learn(long, as: .left)
        let restored = InstrumentButtonBindings(data: bindings.data)
        XCTAssertEqual(restored.action(for: short), .up)
        XCTAssertEqual(restored.action(for: long), .left)
        XCTAssertEqual(restored, bindings)
    }
    func testOrdinaryConflictIsRejectedWithoutChangingEitherBinding() {
        let event = InstrumentButtonEvent(code: 4359, type: 2)!
        let back = InstrumentButtonEvent(code: 4224, type: 4)!
        var bindings = InstrumentButtonBindings()
        bindings.learn(event, as: .up); bindings.learn(back, as: .back)
        XCTAssertEqual(bindings.learn(event, as: .confirm), .up)
        XCTAssertEqual(bindings.event(for: .up), event)
        XCTAssertNil(bindings.event(for: .confirm))
        XCTAssertEqual(bindings.action(for: event), .up)
        bindings.clear(.up)
        XCTAssertNil(bindings.learn(event, as: .confirm))
        XCTAssertEqual(bindings.action(for: event), .confirm)
        bindings.clear(.confirm)
        XCTAssertNil(bindings.action(for: event))
        XCTAssertEqual(bindings.action(for: back), .back)
    }
    func testInvalidStoredBindingsCannotActivateActions() {
        XCTAssertNil(InstrumentButtonEvent(code: 4357, type: 3))
        XCTAssertNil(InstrumentButtonEvent(code: 0, type: 2))
        let invalid = Data(#"{"up":{"code":4357,"type":3},"down":{"code":0,"type":2},"unknown":{"code":4357,"type":2}}"#.utf8)
        XCTAssertEqual(InstrumentButtonBindings(data: invalid), InstrumentButtonBindings())
        XCTAssertEqual(InstrumentButtonBindings(data: Data("broken".utf8)), InstrumentButtonBindings())
        let duplicate = Data(#"{"up":{"code":4357,"type":2},"down":{"code":4357,"type":2}}"#.utf8)
        let bindings = InstrumentButtonBindings(data: duplicate)
        XCTAssertEqual(bindings.action(for: InstrumentButtonEvent(code: 4357, type: 2)!), .up)
        XCTAssertNil(bindings.event(for: .down))
    }
    func testLearnedShortAndLongPressAreRoutedByCallContext() {
        let short = InstrumentButtonEvent(code: 4359, type: 2)!
        let long = InstrumentButtonEvent(code: 4359, type: 4)!
        var bindings = InstrumentButtonBindings()
        XCTAssertNil(bindings.learn(short, as: .phoneToggle))
        XCTAssertNil(bindings.learn(short, as: .confirm))
        XCTAssertNil(bindings.learn(long, as: .endCall))
        XCTAssertNil(bindings.learn(long, as: .playPause))
        let restored = InstrumentButtonBindings(data: bindings.data)
        XCTAssertEqual(restored, bindings)
        XCTAssertEqual(restored.action(for: short), .confirm)
        XCTAssertEqual(restored.action(for: long), .playPause)
        XCTAssertEqual(restored.action(for: short, callContext: .init(hasIncomingCall: true)), .phoneToggle)
        XCTAssertEqual(restored.action(for: long, callContext: .init(hasOngoingCall: true)), .endCall)
        XCTAssertEqual(restored.action(for: short, callContext: .init(hasOngoingCall: true)), .confirm)
    }

    func testAnswerHangupAndOrdinaryActionCanAllUseTheSameShortPress() {
        let event = InstrumentButtonEvent(code: 4359, type: 2)!
        var bindings = InstrumentButtonBindings()
        for action in [InstrumentButtonAction.confirm, .endCall, .phoneToggle] {
            XCTAssertNil(bindings.learn(event, as: action))
        }
        let restored = InstrumentButtonBindings(data: bindings.data)
        XCTAssertEqual(restored.action(for: event), .confirm)
        XCTAssertEqual(restored.action(for: event, callContext: .init(hasIncomingCall: true)), .phoneToggle)
        XCTAssertEqual(restored.action(for: event, callContext: .init(hasOngoingCall: true)), .endCall)
        // 通话等待中，同一输入优先接听来电，只返回一个动作。
        XCTAssertEqual(restored.action(for: event, callContext: .init(hasIncomingCall: true, hasOngoingCall: true)), .phoneToggle)
        XCTAssertEqual(restored.action(for: event, callContext: .idle), .confirm)
    }

    func testCallActionsAreInactiveWithoutTheirMatchingCallPhase() {
        let answer = InstrumentButtonEvent(code: 4359, type: 4)!
        let hangup = InstrumentButtonEvent(code: 4224, type: 2)!
        var bindings = InstrumentButtonBindings()
        bindings.learn(answer, as: .phoneToggle); bindings.learn(hangup, as: .endCall)
        XCTAssertNil(bindings.action(for: answer))
        XCTAssertNil(bindings.action(for: hangup))
        XCTAssertNil(bindings.action(for: answer, callContext: .init(hasOngoingCall: true)))
        XCTAssertNil(bindings.action(for: hangup, callContext: .init(hasIncomingCall: true)))
        XCTAssertEqual(bindings.action(for: answer, callContext: .init(hasIncomingCall: true)), .phoneToggle)
        XCTAssertEqual(bindings.action(for: hangup, callContext: .init(hasOngoingCall: true)), .endCall)
    }

    func testClearingAndRelearningCallBindingPreservesSharedOrdinaryBinding() {
        let event = InstrumentButtonEvent(code: 4359, type: 2)!
        let other = InstrumentButtonEvent(code: 4224, type: 4)!
        var bindings = InstrumentButtonBindings()
        bindings.learn(event, as: .confirm); bindings.learn(event, as: .phoneToggle)
        bindings.learn(event, as: .endCall)
        bindings.clear(.phoneToggle)
        XCTAssertEqual(bindings.action(for: event), .confirm)
        XCTAssertEqual(bindings.event(for: .endCall), event)
        bindings.learn(other, as: .endCall)
        XCTAssertEqual(bindings.action(for: event), .confirm)
        XCTAssertEqual(bindings.action(for: other, callContext: .init(hasOngoingCall: true)), .endCall)
    }

    func testOrdinaryConflictValidationIgnoresCallBindingsAndPreservesExistingAction() {
        let event = InstrumentButtonEvent(code: 4359, type: 2)!
        let original = InstrumentButtonEvent(code: 4224, type: 4)!
        var bindings = InstrumentButtonBindings()
        bindings.learn(original, as: .playPause)
        bindings.learn(event, as: .confirm)
        bindings.learn(event, as: .phoneToggle)
        bindings.learn(event, as: .endCall)
        XCTAssertNil(bindings.conflictingAction(for: event, as: .phoneToggle))
        XCTAssertNil(bindings.conflictingAction(for: event, as: .endCall))
        XCTAssertNil(bindings.conflictingAction(for: event, as: .confirm))
        XCTAssertEqual(bindings.conflictingAction(for: event, as: .playPause), .confirm)
        let before = bindings
        XCTAssertEqual(bindings.learn(event, as: .playPause), .confirm)
        XCTAssertEqual(bindings, before)
        XCTAssertEqual(bindings.event(for: .playPause), original)
    }

    func testNavigationReportsMatchFourByteHIDLayout() {
        XCTAssertEqual(CarPlayNavigationControl.report(.confirm), Data([1,0,0,0]))
        XCTAssertEqual(CarPlayNavigationControl.report(.back), Data([2,0,0,0]))
        XCTAssertEqual(CarPlayNavigationControl.report(.up), Data([0,0,0,255]))
        XCTAssertEqual(CarPlayNavigationControl.report(.down), Data([0,0,0,1]))
        XCTAssertEqual(CarPlayNavigationControl.report(.left), Data([0,129,0,0]))
        XCTAssertEqual(CarPlayNavigationControl.report(.right), Data([0,127,0,0]))
        XCTAssertEqual(CarPlayNavigationControl.release, Data(repeating: 0, count: 4))
    }
}
