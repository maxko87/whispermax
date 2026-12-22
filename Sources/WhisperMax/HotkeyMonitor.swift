import AppKit
import CoreGraphics

/// Watches the keyboard system-wide with a Quartz event tap (needs Accessibility permission,
/// or Input Monitoring in the App Store build).
/// Reports presses of the chosen modifier key, other keys pressed meanwhile, and Escape.
final class HotkeyMonitor {
    /// Marks key events WhisperMax posts itself (the ⌘V paste) so the tap ignores them.
    static let syntheticEventMarker: Int64 = 0x5748_4D58 // "WHMX"

    var hotkey: HotkeyChoice = .fn
    /// Hide fn presses from the rest of macOS, so its own "press fn twice" Dictation shortcut and
    /// the Globe key's emoji picker or input-source switch don't fire on top of WhisperMax.
    /// Keys pressed together with fn still carry the fn flag, so fn + arrow, fn + Delete and the
    /// Globe shortcuts keep working. Listen-only taps (the App Store build) cannot swallow events.
    var hidesFnFromSystem = !Distribution.isAppStore
    var onHotkeyDown: (() -> Void)?
    var onHotkeyUp: (() -> Void)?
    /// Return true to swallow the key event.
    var onOtherKeyDown: ((_ keyCode: Int64, _ flags: CGEventFlags) -> Bool)?
    var onEscape: (() -> Bool)?
    /// Whether the hotkey is held on the keyboard itself, whatever this tap has seen. The self-test
    /// replaces it.
    var isPhysicallyDown: (HotkeyChoice) -> Bool = { choice in
        let key: CGKeyCode
        switch choice {
        case .fn: key = 63
        case .rightOption: key = 61
        case .rightCommand: key = 54
        }
        // Either sign that it is held is enough: ending a dictation early is worse than late.
        return CGEventSource.keyState(.hidSystemState, key: key)
            || (choice == .fn && CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn))
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private(set) var isHotkeyDown = false
    /// Whether the Escape press being held down was swallowed, so that its repeats are too.
    private var escapeSwallowed = false
    /// When the key event being handled happened, on the systemUptime clock; nil between events.
    /// Events wait while the main thread is busy, and a quick tap handled late must still count as
    /// quick, or a double tap turns into two separate presses.
    private(set) var eventTime: TimeInterval?

    var isRunning: Bool { tap != nil }

    /// Returns false when the tap could not be created (usually: no Accessibility permission yet).
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            // The sandbox only allows listen-only taps (Input Monitoring), which cannot swallow keys.
            options: Distribution.isAppStore ? .listenOnly : .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return monitor.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        isHotkeyDown = false
    }

    /// Internal (not private) so the self-test can feed it synthetic events without touching the real keyboard.
    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS turns taps off if a callback is slow; turn it straight back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // Keys released while the tap was off are never reported. Without this the recording
            // would run on until the next press.
            if isHotkeyDown, !isPhysicallyDown(hotkey) {
                isHotkeyDown = false
                onHotkeyUp?()
            }
            return Unmanaged.passUnretained(event)
        case .flagsChanged:
            eventTime = Self.time(of: event)
            defer { eventTime = nil }
            let isFnKey = handleFlags(event)
            return isFnKey && hotkey == .fn && hidesFnFromSystem ? nil : Unmanaged.passUnretained(event)
        case .keyDown:
            if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
                return Unmanaged.passUnretained(event)
            }
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if hotkey == .fn, keyCode == 63 || keyCode == 179 {
                // Tapping the Globe key on its own also sends a key press of its own (code 179), which
                // macOS uses for the emoji picker and input-source switch. It is the fn key itself, not
                // a combo, so it must not cancel a tap that might become a double tap.
                return hidesFnFromSystem ? nil : Unmanaged.passUnretained(event)
            }
            if keyCode == 53 { // Escape
                // Holding Escape repeats it. One press is one Escape: a repeat must not go on to close
                // the Undo that the press just brought up, nor reach the app in front.
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { escapeSwallowed = onEscape?() ?? false }
                return escapeSwallowed ? nil : Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0, isHotkeyDown {
                return Unmanaged.passUnretained(event)
            }
            let swallow = onOtherKeyDown?(keyCode, event.flags) ?? false
            return swallow ? nil : Unmanaged.passUnretained(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    /// Falls back to nil (the time now) when an event carries no believable time.
    private static func time(of event: CGEvent) -> TimeInterval? {
        guard let time = NSEvent(cgEvent: event)?.timestamp else { return nil }
        let age = ProcessInfo.processInfo.systemUptime - time
        return age >= 0 && age < 5 ? time : nil
    }

    /// Returns true when the event is the fn/Globe key itself.
    @discardableResult
    private func handleFlags(_ event: CGEvent) -> Bool {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let raw = event.flags.rawValue
        let isFnKey = keyCode == 63 || keyCode == 179
        let down: Bool
        switch hotkey {
        case .fn:
            // 63 is the fn/Globe key. Other flag changes still carry the fn bit while it is held,
            // so only treat the bit flipping as a press or release.
            let fnBit = event.flags.contains(.maskSecondaryFn)
            if isFnKey {
                down = fnBit
            } else if isHotkeyDown && !fnBit {
                down = false // missed the release somehow
            } else {
                return false
            }
        case .rightOption:
            guard keyCode == 61 else { return false }
            down = raw & 0x40 != 0 // NX_DEVICERALTKEYMASK
        case .rightCommand:
            guard keyCode == 54 else { return false }
            down = raw & 0x10 != 0 // NX_DEVICERCMDKEYMASK
        }
        guard down != isHotkeyDown else { return isFnKey }
        isHotkeyDown = down
        if down { onHotkeyDown?() } else { onHotkeyUp?() }
        return isFnKey
    }
}
