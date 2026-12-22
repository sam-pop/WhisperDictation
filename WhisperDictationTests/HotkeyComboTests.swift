import CoreGraphics
import XCTest
@testable import WhisperDictation

private let space = 49, x = 7
private let leftCtrl = 59, rightCtrl = 62, leftOpt = 58, leftShift = 56, leftCmd = 55

/// Generic mask + device bit, as hardware events report them.
private func flags(_ codes: Int...) -> CGEventFlags {
    let bits: [Int: UInt64] = [
        leftCtrl: CGEventFlags.maskControl.rawValue | 0x01,
        rightCtrl: CGEventFlags.maskControl.rawValue | 0x2000,
        leftOpt: CGEventFlags.maskAlternate.rawValue | 0x20,
        leftShift: CGEventFlags.maskShift.rawValue | 0x02,
        leftCmd: CGEventFlags.maskCommand.rawValue | 0x08,
    ]
    return CGEventFlags(rawValue: codes.reduce(0) { $0 | bits[$1]! })
}

/// Modifier + key, e.g. Left Control + Space.
final class HotkeyComboModifierPlusKeyTests: XCTestCase {
    private var combo = HotkeyCombo()

    private func send(_ type: CGEventType, _ code: Int, _ f: CGEventFlags, repeating: Bool = false) -> HotkeyCombo.Outcome {
        combo.handle(type: type, keyCode: code, flags: f, isRepeat: repeating, trigger: space, modifier: leftCtrl)
    }

    func testPressAndReleaseKeyFirst() {
        XCTAssertEqual(send(.flagsChanged, leftCtrl, flags(leftCtrl)), .passThrough)
        XCTAssertEqual(send(.keyDown, space, flags(leftCtrl)), .press)
        XCTAssertEqual(send(.keyDown, space, flags(leftCtrl), repeating: true), .swallow)
        XCTAssertEqual(send(.keyUp, space, flags(leftCtrl)), .release)
        XCTAssertEqual(send(.flagsChanged, leftCtrl, []), .passThrough)
    }

    /// Letting go of the modifier first ends dictation, and the still-held key must
    /// not type its autorepeats into the focused app.
    func testReleasingModifierFirstEndsAndKeepsSwallowingTheKey() {
        _ = send(.keyDown, space, flags(leftCtrl))
        XCTAssertEqual(send(.flagsChanged, leftCtrl, []), .releaseAndPassThrough)
        XCTAssertEqual(send(.keyDown, space, [], repeating: true), .swallow)
        XCTAssertEqual(send(.keyUp, space, []), .swallow)
        XCTAssertEqual(send(.keyDown, space, []), .passThrough)
    }

    func testKeyWithoutExactModifierPassesThrough() {
        XCTAssertEqual(send(.keyDown, space, []), .passThrough)
        XCTAssertEqual(send(.keyDown, space, flags(rightCtrl)), .passThrough)
        XCTAssertEqual(send(.keyDown, space, flags(leftCtrl, leftShift)), .passThrough)
        XCTAssertEqual(send(.keyDown, x, flags(leftCtrl)), .passThrough)
    }

    /// The recorder finishes while the keys are still down; their autorepeat must
    /// not start dictation the moment the monitor is back.
    func testAutorepeatNeverStartsDictation() {
        XCTAssertEqual(send(.keyDown, space, flags(leftCtrl), repeating: true), .swallow)
        XCTAssertFalse(combo.reset())
        XCTAssertEqual(send(.keyDown, space, [], repeating: true), .passThrough, "plain held Space still repeats")
    }

    /// Some keyboards/remappers report only the generic mask, no left/right bits.
    func testWorksWithoutDeviceBits() {
        XCTAssertEqual(send(.keyDown, space, .maskControl), .press)
    }

    func testResetReportsWhetherItWasHeld() {
        XCTAssertFalse(combo.reset())
        _ = send(.keyDown, space, flags(leftCtrl))
        XCTAssertTrue(combo.reset())
        XCTAssertEqual(send(.keyUp, space, flags(leftCtrl)), .passThrough)
    }
}

/// Modifier + modifier, e.g. Left Control + Left Option.
final class HotkeyComboTwoModifiersTests: XCTestCase {
    private var combo = HotkeyCombo()

    private func send(_ code: Int, _ f: CGEventFlags) -> HotkeyCombo.Outcome {
        combo.handle(type: .flagsChanged, keyCode: code, flags: f, isRepeat: false, trigger: leftOpt, modifier: leftCtrl)
    }

    func testEitherOrderPressesAndEitherReleaseEnds() {
        XCTAssertEqual(send(leftCtrl, flags(leftCtrl)), .passThrough)
        XCTAssertEqual(send(leftOpt, flags(leftCtrl, leftOpt)), .pressAndPassThrough)
        XCTAssertEqual(send(leftCtrl, flags(leftOpt)), .releaseAndPassThrough)
        XCTAssertEqual(send(leftOpt, []), .passThrough)

        XCTAssertEqual(send(leftOpt, flags(leftOpt)), .passThrough)
        XCTAssertEqual(send(leftCtrl, flags(leftCtrl, leftOpt)), .pressAndPassThrough)
        XCTAssertEqual(send(leftOpt, flags(leftCtrl)), .releaseAndPassThrough)
    }

    func testThirdModifierPreventsPress() {
        XCTAssertEqual(send(leftOpt, flags(leftCtrl, leftOpt, leftShift)), .passThrough)
        XCTAssertEqual(send(leftShift, flags(leftCtrl, leftOpt)), .passThrough)
    }
}

final class HotkeyRecordingTests: XCTestCase {
    private var recording = HotkeyRecording()

    /// The reported bug: the first modifier was committed on its own.
    func testModifierThenKeyRecordsBoth() {
        XCTAssertNil(recording.modifierChanged(leftCmd, isPressed: true))
        XCTAssertEqual(recording.keyDown(x), Hotkey(keyCode: x, modifier: leftCmd))
    }

    func testTwoModifiersRecordBoth() {
        XCTAssertNil(recording.modifierChanged(leftCtrl, isPressed: true))
        XCTAssertEqual(recording.modifierChanged(leftOpt, isPressed: true), Hotkey(keyCode: leftOpt, modifier: leftCtrl))
    }

    func testModifierAloneRecordsOnRelease() {
        XCTAssertNil(recording.modifierChanged(leftOpt, isPressed: true))
        XCTAssertEqual(recording.modifierChanged(leftOpt, isPressed: false), Hotkey(keyCode: leftOpt, modifier: nil))
    }

    func testPlainKeyRecordsAlone() {
        XCTAssertEqual(recording.keyDown(x), Hotkey(keyCode: x, modifier: nil))
    }

    func testReleaseOfAKeyHeldBeforeRecordingIsIgnored() {
        XCTAssertNil(recording.modifierChanged(leftOpt, isPressed: false))
    }

    /// Caps Lock's flag is a lock state, not "held", so it can't be half of a combo.
    func testCapsLockRecordsAlone() {
        XCTAssertEqual(recording.modifierChanged(57, isPressed: true), Hotkey(keyCode: 57, modifier: nil))
        XCTAssertEqual(recording.modifierChanged(57, isPressed: false), Hotkey(keyCode: 57, modifier: nil))
    }
}

final class HotkeySettingsAndLabelTests: XCTestCase {
    func testHotkeyRoundTripsAndSingleKeyClearsModifier() {
        let settings = AppSettings.shared
        let original = settings.hotkey
        defer { settings.hotkey = original }

        settings.hotkey = Hotkey(keyCode: space, modifier: leftCtrl)
        XCTAssertEqual(settings.hotkey, Hotkey(keyCode: space, modifier: leftCtrl))
        settings.hotkey = Hotkey(keyCode: 61, modifier: nil)
        XCTAssertEqual(settings.hotkey, Hotkey(keyCode: 61, modifier: nil))
    }

    func testComboLabels() {
        let combo = Hotkey(keyCode: x, modifier: leftCmd)
        XCTAssertEqual(KeyCodeNames.descriptiveLabel(for: combo, layoutFallback: { _ in "X" }), "⌘  Left Command + X")
        XCTAssertEqual(KeyCodeNames.shortLabel(for: combo, layoutFallback: { _ in "X" }), "L⌘ + X")
        XCTAssertEqual(KeyCodeNames.shortLabel(for: Hotkey(keyCode: 61, modifier: nil)), "R⌥")
    }
}

/// Real CGEvents through the tap handler, with the combo read from settings.
final class HotkeyMonitorComboWiringTests: XCTestCase {
    func testComboStartsAndStopsAndSwallowsOnlyTheTrigger() throws {
        let settings = AppSettings.shared
        let original = settings.hotkey
        defer { settings.hotkey = original }
        settings.hotkey = Hotkey(keyCode: space, modifier: leftCtrl)

        let down = expectation(description: "key down"), up = expectation(description: "key up")
        let monitor = HotkeyMonitor(onKeyDown: { down.fulfill() }, onKeyUp: { up.fulfill() })
        func reachesApp(_ code: Int, keyDown: Bool, _ f: CGEventFlags) throws -> Bool {
            let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: keyDown))
            event.flags = f
            event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)  // as if from hardware
            return monitor.handleEvent(type: keyDown ? .keyDown : .keyUp, event: event) != nil
        }

        XCTAssertTrue(try reachesApp(space, keyDown: true, []), "plain Space still types")
        XCTAssertTrue(try reachesApp(space, keyDown: false, []))
        XCTAssertFalse(try reachesApp(space, keyDown: true, flags(leftCtrl)))
        XCTAssertFalse(try reachesApp(space, keyDown: false, flags(leftCtrl)))
        wait(for: [down, up], timeout: 1, enforceOrder: true)
    }

    /// Settings stops the monitor to record a new hotkey; a hold cut off by that
    /// must still end, or push-to-talk stays recording.
    func testStoppingMidHoldDeliversTheOwedKeyUp() throws {
        let settings = AppSettings.shared
        let original = settings.hotkey
        defer { settings.hotkey = original }
        settings.hotkey = Hotkey(keyCode: space, modifier: leftCtrl)

        let up = expectation(description: "key up")
        let monitor = HotkeyMonitor(onKeyDown: {}, onKeyUp: { up.fulfill() })
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(space), keyDown: true))
        event.flags = flags(leftCtrl)
        event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)  // as if from hardware
        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: event))
        monitor.stop()
        wait(for: [up], timeout: 1)
    }
}
