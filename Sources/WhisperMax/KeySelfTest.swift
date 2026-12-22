import CoreGraphics
import Foundation

/// Feeds hand-built key events straight into HotkeyMonitor's handler (nothing is posted to the
/// system) and checks it reports presses, releases, combos and Escape correctly.
enum KeySelfTest {
    static func run() -> Bool {
        var log: [String] = []
        let monitor = HotkeyMonitor()
        monitor.onHotkeyDown = { log.append("down") }
        monitor.onHotkeyUp = { log.append("up") }
        monitor.onOtherKeyDown = { code, _ in log.append("key\(code)"); return code == 49 }
        var escapeTaken = true
        monitor.onEscape = { log.append("esc"); return escapeTaken }

        func flags(_ keyCode: CGKeyCode, _ flags: CGEventFlags, raw: UInt64 = 0) -> CGEvent {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)!
            e.type = .flagsChanged
            e.flags = CGEventFlags(rawValue: flags.rawValue | raw)
            return e
        }
        func key(_ keyCode: CGKeyCode, _ flags: CGEventFlags = []) -> CGEvent {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)!
            e.flags = flags
            return e
        }
        var failures = 0
        func check(_ name: String, _ expected: [String], swallowed: [Bool]? = nil, _ body: () -> [Bool]) {
            log = []
            let results = body()
            var ok = log == expected
            if let swallowed, swallowed != results { ok = false }
            print("\(ok ? "ok  " : "FAIL") \(name): \(log) swallowed=\(results)")
            if !ok { failures += 1 }
        }

        monitor.hotkey = .fn
        let fnHidden = monitor.hidesFnFromSystem
        check("fn press and release, hidden from macOS", ["down", "up"], swallowed: [fnHidden, fnHidden]) {
            [monitor.handle(type: .flagsChanged, event: flags(63, .maskSecondaryFn)) == nil,
             monitor.handle(type: .flagsChanged, event: flags(63, [])) == nil]
        }
        check("shift while holding fn is not a release", ["down", "up"]) {
            [monitor.handle(type: .flagsChanged, event: flags(63, .maskSecondaryFn)) == nil,
             monitor.handle(type: .flagsChanged, event: flags(56, [.maskSecondaryFn, .maskShift])) == nil,
             monitor.handle(type: .flagsChanged, event: flags(63, [])) == nil]
        }
        check("arrow key while holding fn reaches the combo handler", ["down", "key126", "up"], swallowed: [fnHidden, false, fnHidden]) {
            [monitor.handle(type: .flagsChanged, event: flags(63, .maskSecondaryFn)) == nil,
             monitor.handle(type: .keyDown, event: key(126, [.maskSecondaryFn, .maskNumericPad])) == nil,
             monitor.handle(type: .flagsChanged, event: flags(63, [])) == nil]
        }
        check("fn + space is swallowed", ["down", "key49", "up"], swallowed: [fnHidden, true, fnHidden]) {
            [monitor.handle(type: .flagsChanged, event: flags(63, .maskSecondaryFn)) == nil,
             monitor.handle(type: .keyDown, event: key(49, .maskSecondaryFn)) == nil,
             monitor.handle(type: .flagsChanged, event: flags(63, [])) == nil]
        }
        check("the Globe key's own key press during a tap is not a combo", ["down", "up"], swallowed: [fnHidden, fnHidden, fnHidden]) {
            [monitor.handle(type: .flagsChanged, event: flags(63, .maskSecondaryFn)) == nil,
             monitor.handle(type: .keyDown, event: key(179, .maskSecondaryFn)) == nil,
             monitor.handle(type: .flagsChanged, event: flags(63, [])) == nil]
        }
        check("escape goes to the escape handler", ["esc"], swallowed: [true]) {
            [monitor.handle(type: .keyDown, event: key(53)) == nil]
        }
        func heldEscape() -> [Bool] {
            let again = key(53)
            again.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            return [key(53), again, again].map { monitor.handle(type: .keyDown, event: $0) == nil }
        }
        check("holding escape is one escape, so it can't cancel and then close Undo", ["esc"], swallowed: [true, true, true], heldEscape)
        escapeTaken = false
        check("holding an escape we don't need reaches the app in front", ["esc"], swallowed: [false, false, false], heldEscape)
        check("our own pasted ⌘V is ignored", [], swallowed: [false]) {
            let e = key(9, .maskCommand)
            e.setIntegerValueField(.eventSourceUserData, value: HotkeyMonitor.syntheticEventMarker)
            return [monitor.handle(type: .keyDown, event: e) == nil]
        }
        check("shift while holding fn still reaches macOS", ["down", "up"], swallowed: [fnHidden, false, fnHidden]) {
            [monitor.handle(type: .flagsChanged, event: flags(63, .maskSecondaryFn)) == nil,
             monitor.handle(type: .flagsChanged, event: flags(56, [.maskSecondaryFn, .maskShift])) == nil,
             monitor.handle(type: .flagsChanged, event: flags(63, [])) == nil]
        }
        check("left option does nothing when the hotkey is fn", [], swallowed: [false]) {
            [monitor.handle(type: .flagsChanged, event: flags(58, .maskAlternate, raw: 0x20)) == nil]
        }

        monitor.hotkey = .rightOption
        check("right option press and release reaches macOS", ["down", "up"], swallowed: [false, false]) {
            [monitor.handle(type: .flagsChanged, event: flags(61, .maskAlternate, raw: 0x40)) == nil,
             monitor.handle(type: .flagsChanged, event: flags(61, [])) == nil]
        }
        check("left option is not right option", []) {
            [monitor.handle(type: .flagsChanged, event: flags(58, .maskAlternate, raw: 0x20)) == nil]
        }
        print(failures == 0 ? "All key checks passed" : "\(failures) key checks failed")
        return failures == 0
    }
}
