import Cocoa
import CoreGraphics
import os

/// A dictation hotkey: one key, or a key plus a modifier held with it.
struct Hotkey: Equatable {
    var keyCode: Int
    var modifier: Int?
}

/// Tracks a two-key hotkey: a trigger key plus one modifier held with it. The trigger
/// may itself be a modifier (⌃⌥), in which case the press order doesn't matter.
struct HotkeyCombo {
    enum Outcome: Equatable {
        case press, release, swallow, passThrough
        /// Modifier events always reach the focused app, so its modifier state never
        /// sticks; these also start/stop dictation.
        case pressAndPassThrough, releaseAndPassThrough
    }

    private var isHeld = false
    /// The trigger's key-down was swallowed, so its autorepeats and key-up must be
    /// too, even when the modifier was let go first.
    private var isTriggerDown = false

    /// Forgets the held keys. Returns true if the combo was held, i.e. a release is owed.
    mutating func reset() -> Bool {
        defer { self = HotkeyCombo() }
        return isHeld
    }

    mutating func handle(type: CGEventType, keyCode: Int, flags: CGEventFlags, isRepeat: Bool,
                         trigger: Int, modifier: Int) -> Outcome {
        let isModifierDown = HotkeyMonitor.isModifierPressed(keyCode: modifier, flags: flags)

        if type == .flagsChanged {
            let triggerIsModifier = KeyCodeNames.isModifier(trigger)
            let isTriggerPressed = !triggerIsModifier
                || HotkeyMonitor.isModifierPressed(keyCode: trigger, flags: flags)
            if isHeld, !(isModifierDown && isTriggerPressed) {
                isHeld = false
                return .releaseAndPassThrough
            }
            if !isHeld, triggerIsModifier, keyCode == trigger || keyCode == modifier,
               isModifierDown, isTriggerPressed,
               Self.hasNoOtherModifiers(flags, besides: [trigger, modifier]) {
                isHeld = true
                return .pressAndPassThrough
            }
            return .passThrough
        }

        guard keyCode == trigger else { return .passThrough }
        if type == .keyUp {
            guard isTriggerDown else { return .passThrough }
            isTriggerDown = false
            guard isHeld else { return .swallow }
            isHeld = false
            return .release
        }
        guard type == .keyDown else { return .passThrough }
        if isTriggerDown { return .swallow }
        guard isModifierDown, Self.hasNoOtherModifiers(flags, besides: [modifier]) else {
            return .passThrough
        }
        // Still held from recording it in Settings: not a new press.
        if isRepeat { return .swallow }
        isTriggerDown = true
        isHeld = true
        return .press
    }

    /// ⌃Space must not fire on ⌃⇧Space, which is a different shortcut. Compares generic
    /// masks because some sources report no left/right bits. Fn is ignored: macOS sets
    /// its flag on every arrow and function key.
    private static func hasNoOtherModifiers(_ flags: CGEventFlags, besides codes: [Int]) -> Bool {
        var others = flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        for code in codes {
            switch code {
            case 54, 55: others.remove(.maskCommand)
            case 56, 60: others.remove(.maskShift)
            case 58, 61: others.remove(.maskAlternate)
            case 59, 62: others.remove(.maskControl)
            default: break
            }
        }
        return others.isEmpty
    }
}

/// Turns key events into a `Hotkey` while Settings is recording one. A modifier waits
/// for a second key; released on its own, it becomes a single-key hotkey.
struct HotkeyRecording {
    private var heldModifier: Int?

    mutating func modifierChanged(_ code: Int, isPressed: Bool) -> Hotkey? {
        // Caps Lock's flag is a lock state, not "held", so it only works alone.
        if code == 57 { return Hotkey(keyCode: code, modifier: nil) }
        if isPressed {
            if let heldModifier { return Hotkey(keyCode: code, modifier: heldModifier) }
            heldModifier = code
            return nil
        }
        return code == heldModifier ? Hotkey(keyCode: code, modifier: nil) : nil
    }

    func keyDown(_ code: Int) -> Hotkey {
        Hotkey(keyCode: code, modifier: heldModifier)
    }
}

final class HotkeyMonitor {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retainedSelfPtr: UnsafeMutableRawPointer?
    private let onKeyDown: () -> Void
    private let onKeyUp: () -> Void
    private let lock = os_unfair_lock_t.allocate(capacity: 1)

    private var monitoredKeyCode: CGKeyCode {
        CGKeyCode(AppSettings.shared.hotkeyKeyCode)
    }

    private var isModifierKey: Bool {
        KeyCodeNames.isModifier(Int(monitoredKeyCode))
    }

    private var isKeyHeld = false
    private var combo = HotkeyCombo()

    /// Forgets any held hotkey; true if one was held, i.e. a key-up is owed.
    private func resetHeld() -> Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        let wasComboHeld = combo.reset()
        defer { isKeyHeld = false }
        return isKeyHeld || wasComboHeld
    }

    init(onKeyDown: @escaping () -> Void, onKeyUp: @escaping () -> Void) {
        self.onKeyDown = onKeyDown
        self.onKeyUp = onKeyUp
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        stop()
        lock.deallocate()
    }

    func start() {
        guard eventTap == nil else { return }
        fputs("[HotkeyMonitor] Starting... hotkey=\(AppSettings.shared.hotkey)\n", stderr)

        let eventMask = (1 << CGEventType.keyDown.rawValue) |
                        (1 << CGEventType.keyUp.rawValue) |
                        (1 << CGEventType.flagsChanged.rawValue)

        let selfPtr = Unmanaged.passRetained(self).toOpaque()

        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventMask),
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handleEvent(type: type, event: event)
            },
            userInfo: selfPtr
        )

        guard let eventTap else {
            fputs("[HotkeyMonitor] FAILED to create event tap! Grant Accessibility permission in System Settings.\n", stderr)
            Unmanaged<HotkeyMonitor>.fromOpaque(selfPtr).release()
            return
        }

        fputs("[HotkeyMonitor] Event tap created successfully\n", stderr)
        retainedSelfPtr = selfPtr

        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)

        // Watchdog: macOS silently disables taps when Accessibility permission is stale.
        // Schedule explicitly on main run loop to guarantee it fires.
        startTapWatchdog()
    }

    private var watchdogTimer: Timer?

    private func startTapWatchdog() {
        watchdogTimer?.invalidate()
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self, let tap = self.eventTap else { return }
            if !CGEvent.tapIsEnabled(tap: tap) {
                fputs("[HotkeyMonitor] Event tap was disabled by macOS! Re-enabling...\n", stderr)
                CGEvent.tapEnable(tap: tap, enable: true)
                // The tap was disabled — any in-flight key-down lost its key-up event.
                // Reset the held state so the next press is accepted, AND synthesize the missed
                // key-up so DictationEngine can recover (otherwise it stays stuck in
                // .recording for push-to-talk, or in `isHoldingForToggle = true` with a
                // pending work item for toggle mode).
                if self.resetHeld() {
                    DispatchQueue.main.async { self.onKeyUp() }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    func stop() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            if let runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            }
            self.eventTap = nil
            self.runLoopSource = nil
        }
        if let ptr = retainedSelfPtr {
            Unmanaged<HotkeyMonitor>.fromOpaque(ptr).release()
            retainedSelfPtr = nil
        }
        // Stopped mid-hold: the real key-up will never be seen. Capture the closure,
        // not self — stop() also runs from deinit.
        if resetHeld() {
            let onKeyUp = onKeyUp
            DispatchQueue.main.async { onKeyUp() }
        }
    }

    enum NonModifierDecision: Equatable { case press, release, swallow, passThrough }

    /// What a key-down/up of a NON-modifier hotkey does. A held key autorepeats
    /// key-downs; those are swallowed so they never reach the focused app.
    static func nonModifierDecision(isKeyDown: Bool, isHeld: Bool, isRepeat: Bool = false) -> NonModifierDecision {
        switch (isKeyDown, isHeld) {
        case (true, false): return isRepeat ? .swallow : .press
        case (true, true): return .swallow
        case (false, true): return .release
        case (false, false): return .passThrough
        }
    }

    /// True for events our own process posted. TextInjector types as virtualKey 0
    /// (the A key), so with an "A" hotkey our typing would otherwise be swallowed
    /// as hotkey presses and cancel the transcription it belongs to.
    static func isOwnEvent(sourcePID: Int64) -> Bool {
        sourcePID == Int64(getpid())
    }

    /// Returns the event unretained: the tap's caller owns it and releases it itself.
    func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if Self.isOwnEvent(sourcePID: event.getIntegerValueField(.eventSourceUnixProcessID)) {
            return Unmanaged.passUnretained(event)
        }
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))

        let hotkey = AppSettings.shared.hotkey
        if let modifier = hotkey.modifier {
            os_unfair_lock_lock(lock)
            let outcome = combo.handle(
                type: type, keyCode: Int(keyCode), flags: event.flags,
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                trigger: hotkey.keyCode, modifier: modifier)
            os_unfair_lock_unlock(lock)
            switch outcome {
            case .press, .pressAndPassThrough: DispatchQueue.main.async { self.onKeyDown() }
            case .release, .releaseAndPassThrough: DispatchQueue.main.async { self.onKeyUp() }
            case .swallow, .passThrough: break
            }
            switch outcome {
            case .press, .release, .swallow: return nil
            case .passThrough, .pressAndPassThrough, .releaseAndPassThrough:
                return Unmanaged.passUnretained(event)
            }
        }

        if isModifierKey {
            if type == .flagsChanged && keyCode == monitoredKeyCode {
                let flags = event.flags
                let isPressed = Self.isModifierPressed(keyCode: Int(monitoredKeyCode), flags: flags)
                os_unfair_lock_lock(lock)
                let wasHeld = isKeyHeld
                if isPressed && !wasHeld {
                    isKeyHeld = true
                    os_unfair_lock_unlock(lock)
                    DispatchQueue.main.async { self.onKeyDown() }
                    return nil
                } else if !isPressed && wasHeld {
                    isKeyHeld = false
                    os_unfair_lock_unlock(lock)
                    DispatchQueue.main.async { self.onKeyUp() }
                    return nil
                }
                os_unfair_lock_unlock(lock)
            }
        } else {
            if keyCode == monitoredKeyCode, type == .keyDown || type == .keyUp {
                os_unfair_lock_lock(lock)
                let decision = Self.nonModifierDecision(
                    isKeyDown: type == .keyDown, isHeld: isKeyHeld,
                    isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
                switch decision {
                case .press: isKeyHeld = true
                case .release: isKeyHeld = false
                case .swallow, .passThrough: break
                }
                os_unfair_lock_unlock(lock)
                switch decision {
                case .press:
                    DispatchQueue.main.async { self.onKeyDown() }
                    return nil
                case .release:
                    DispatchQueue.main.async { self.onKeyUp() }
                    return nil
                case .swallow:
                    return nil
                case .passThrough:
                    break
                }
            }
        }

        return Unmanaged.passUnretained(event)
    }

    /// Device-dependent (sided) modifier bits, IOKit's NX_DEVICE*KEYMASK values:
    /// this key's own bit, and both sides of its family.
    private static let sidedModifierBits: [Int: (own: UInt64, family: UInt64)] = [
        58: (0x20, 0x60), 61: (0x40, 0x60),        // L/R Option
        59: (0x01, 0x2001), 62: (0x2000, 0x2001),  // L/R Control
        56: (0x02, 0x06), 60: (0x04, 0x06),        // L/R Shift
        55: (0x08, 0x18), 54: (0x10, 0x18),        // L/R Command
    ]

    /// Whether the modifier hotkey `keyCode` is down in a flagsChanged event.
    /// Sided keys read their own device bit: the generic mask stays set while the
    /// OTHER side is held, so releasing the hotkey then was never seen. Sources
    /// that report no device bits for the family fall back to the generic mask.
    static func isModifierPressed(keyCode code: Int, flags: CGEventFlags) -> Bool {
        if let bits = sidedModifierBits[code], flags.rawValue & bits.family != 0 {
            return flags.rawValue & bits.own != 0
        }
        switch code {
        case 58, 61: return flags.contains(.maskAlternate)
        case 59, 62: return flags.contains(.maskControl)
        case 56, 60: return flags.contains(.maskShift)
        case 54, 55: return flags.contains(.maskCommand)
        case 57:     return flags.contains(.maskAlphaShift)
        case 63:     return flags.contains(.maskSecondaryFn)
        default:     return false
        }
    }
}
