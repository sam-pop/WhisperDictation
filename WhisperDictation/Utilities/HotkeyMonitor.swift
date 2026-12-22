import Cocoa
import CoreGraphics
import os

/// Turns the Settings recorder's key events into a hotkey. A modifier alone can't be
/// committed on key-down (it may be the first half of a combo), so it commits on
/// release; anything pressed while it is held completes a two-key combo.
struct HotkeyCapture {
    private(set) var held: Int?

    mutating func keyDown(_ code: Int) -> Hotkey? {
        Hotkey(keyCode: code, modifier: held)
    }

    mutating func modifierChanged(_ code: Int, isDown: Bool) -> Hotkey? {
        if code == 57 { return Hotkey(keyCode: code) }  // Caps Lock reports its lock state, not being held
        if isDown {
            if let held, held != code { return Hotkey(keyCode: code, modifier: held) }
            held = code
            return nil
        }
        return held == code ? Hotkey(keyCode: code) : nil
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
    private var combo = ComboMatcher()
    private var isPaused = false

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
        fputs("[HotkeyMonitor] Starting... keyCode=\(monitoredKeyCode) isModifier=\(isModifierKey)\n", stderr)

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
                // Unretained: the caller owns the event; retaining it leaks every keystroke.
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
                // Reset isKeyHeld so the next press is accepted, AND synthesize the missed
                // key-up so DictationEngine can recover (otherwise it stays stuck in
                // .recording for push-to-talk, or in `isHoldingForToggle = true` with a
                // pending work item for toggle mode).
                self.releaseIfHeld()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    /// Forget a held hotkey and deliver the key-up the tap will no longer see.
    private func releaseIfHeld() {
        os_unfair_lock_lock(lock)
        let wasHeld = isKeyHeld || combo.isHeld
        if isKeyHeld, !isModifierKey { combo.consumedKeys.insert(Int(monitoredKeyCode)) }
        isKeyHeld = false
        combo.isHeld = false
        combo.isFnHeld = false  // its release may be lost; require a fresh press
        os_unfair_lock_unlock(lock)
        // Capture the closure, not self: stop() also runs from deinit.
        if wasHeld { DispatchQueue.main.async { [onKeyUp] in onKeyUp() } }
    }

    /// Let every key through while Settings records a hotkey or changes it. The tap
    /// stays installed, so resuming can't fail.
    func pause() {
        releaseIfHeld()
        os_unfair_lock_lock(lock)
        isPaused = true
        os_unfair_lock_unlock(lock)
    }

    /// - Parameter code: a regular key the recorder just took. It is still down, so
    ///   its repeats and key-up are kept from the app.
    func resume(swallowing code: Int? = nil) {
        os_unfair_lock_lock(lock)
        isPaused = false
        if let code, !KeyCodeNames.isModifier(code) { combo.consumedKeys.insert(code) }
        os_unfair_lock_unlock(lock)
    }

    func stop() {
        releaseIfHeld()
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

    /// Internal for tests; otherwise only the tap callback calls it.
    func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if Self.isOwnEvent(sourcePID: event.getIntegerValueField(.eventSourceUnixProcessID)) {
            return Unmanaged.passUnretained(event)
        }
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))

        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        os_unfair_lock_lock(lock)
        let paused = isPaused
        let isOldTail = paused && combo.consumeTail(type: type, keyCode: Int(keyCode), isRepeat: isRepeat)
        os_unfair_lock_unlock(lock)
        if isOldTail { return nil }
        if paused { return Unmanaged.passUnretained(event) }

        let hotkey = AppSettings.shared.hotkey
        if hotkey.modifier != nil {
            os_unfair_lock_lock(lock)
            let result = combo.handle(type: type, keyCode: Int(keyCode), flags: event.flags,
                                      isRepeat: isRepeat, hotkey: hotkey)
            os_unfair_lock_unlock(lock)
            switch result.edge {
            case .press: DispatchQueue.main.async { self.onKeyDown() }
            case .release: DispatchQueue.main.async { self.onKeyUp() }
            case nil: break
            }
            return result.swallow ? nil : Unmanaged.passUnretained(event)
        }

        // The rest of a key press that belonged to a previous hotkey.
        os_unfair_lock_lock(lock)
        let isTail = combo.consumeTail(type: type, keyCode: Int(keyCode), isRepeat: isRepeat)
        os_unfair_lock_unlock(lock)
        if isTail { return nil }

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
                let decision = Self.nonModifierDecision(isKeyDown: type == .keyDown, isHeld: isKeyHeld, isRepeat: isRepeat)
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

    /// Press/release tracking for a two-key hotkey (held modifier + key, or two
    /// modifiers in either order). Pure, so it is testable without an event tap.
    struct ComboMatcher {
        enum Edge { case press, release }
        struct Result: Equatable { var edge: Edge?; var swallow: Bool }

        var isHeld = false
        /// Regular keys whose down was swallowed, so their repeats and up must be too,
        /// even after the modifier is released or the hotkey changed. Otherwise they
        /// would start typing.
        var consumedKeys: Set<Int> = []
        /// Fn's own state: macOS also sets the Fn flag on F-key and arrow events.
        var isFnHeld = false

        /// True if the event is a repeat or the key-up of a consumed key.
        mutating func consumeTail(type: CGEventType, keyCode: Int, isRepeat: Bool) -> Bool {
            guard consumedKeys.contains(keyCode), type == .keyDown || type == .keyUp else { return false }
            if type == .keyDown, isRepeat { return true }
            consumedKeys.remove(keyCode)  // up, or a fresh down whose up was missed
            return type == .keyUp
        }

        mutating func handle(type: CGEventType, keyCode: Int, flags: CGEventFlags,
                             isRepeat: Bool, hotkey: Hotkey) -> Result {
            guard let modifier = hotkey.modifier else { return Result(edge: nil, swallow: false) }
            if type == .flagsChanged, keyCode == 63 { isFnHeld = flags.contains(.maskSecondaryFn) }
            let isTail = consumeTail(type: type, keyCode: keyCode, isRepeat: isRepeat)
            let modifierDown = isModifierPressed(keyCode: modifier, flags: flags) && (modifier != 63 || isFnHeld)

            switch type {
            case .flagsChanged:
                // Modifier events are never swallowed: an app that saw a modifier go
                // down must see it come up.
                let keyIsModifier = KeyCodeNames.isModifier(hotkey.keyCode)
                let allDown = modifierDown && (!keyIsModifier || isModifierPressed(keyCode: hotkey.keyCode, flags: flags))
                if isHeld, !allDown {
                    isHeld = false
                    return Result(edge: .release, swallow: false)
                }
                // Only one of the hotkey's own keys going down presses it, not an
                // extra modifier being let go.
                if !isHeld, keyIsModifier, allDown, keyCode == modifier || keyCode == hotkey.keyCode,
                   hasNoExtraModifiers(flags, hotkey) {
                    isHeld = true
                    return Result(edge: .press, swallow: false)
                }
                return Result(edge: nil, swallow: false)

            case .keyDown where keyCode == hotkey.keyCode:
                let matches = modifierDown && hasNoExtraModifiers(flags, hotkey)
                if isRepeat { return Result(edge: nil, swallow: isTail) }  // a repeat never presses
                guard matches else { return Result(edge: nil, swallow: false) }
                consumedKeys.insert(keyCode)
                guard !isHeld else { return Result(edge: nil, swallow: true) }
                isHeld = true
                return Result(edge: .press, swallow: true)

            case .keyUp where keyCode == hotkey.keyCode:
                let result = Result(edge: isHeld ? .release : nil, swallow: isTail)
                isHeld = false
                return result

            default:
                return Result(edge: nil, swallow: isTail)
            }
        }

        /// ⌘S must not fire on ⌘⇧S. Fn is ignored: macOS also sets its flag for
        /// arrow and function keys.
        private func hasNoExtraModifiers(_ flags: CGEventFlags, _ hotkey: Hotkey) -> Bool {
            let own = [hotkey.modifier, hotkey.keyCode].compactMap { $0 }
            return [[54, 55], [56, 60], [58, 61], [59, 62]].allSatisfy { family in
                family.contains(where: own.contains) || !family.contains { isModifierPressed(keyCode: $0, flags: flags) }
            }
        }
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
    /// ponytail: on such sources a Left+Right pair of one family fires on either key;
    /// track each side's flagsChanged if that ever matters.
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
