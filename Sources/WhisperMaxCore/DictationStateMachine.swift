import Foundation

/// What the hotkey is doing right now.
public enum DictationMode: Equatable, Sendable {
    /// Nothing happening.
    case idle
    /// Hotkey is down and audio is being captured. Released after `holdThreshold`
    /// this is push-to-talk; released sooner it might be the first half of a double tap.
    case pressed
    /// Hotkey was tapped briefly; still recording while we wait to see if a second tap follows.
    case awaitingSecondTap
    /// Locked recording after a double tap (or hotkey + Space). The next press finishes.
    case handsFree
    /// Hotkey was combined with another key (fn + arrow etc). Ignore until it is released.
    case suppressed
}

/// Side effects the controller should perform after a transition.
public enum DictationAction: Equatable, Sendable {
    case startRecording
    case finishRecording
    /// It was never meant as a dictation (a key combo or a stray tap), so drop it without a word.
    case cancelRecording
    /// Escape during a dictation. It may have been an accident, so offer to undo it.
    case cancelWithUndo
    case enterHandsFree
    case scheduleTapTimeout(TimeInterval)
}

/// Pure state machine for "hold to talk, double tap to lock" on a single modifier key.
/// Times are seconds from any monotonic clock; the controller passes them in so tests can drive it.
public struct DictationStateMachine: Sendable {
    public private(set) var mode: DictationMode = .idle
    /// Holding at least this long counts as push-to-talk.
    public var holdThreshold: TimeInterval
    /// After a short tap, a second press within this window locks recording on.
    public var doubleTapWindow: TimeInterval

    private var pressTime: TimeInterval = 0
    private var tapReleaseTime: TimeInterval = 0

    public init(holdThreshold: TimeInterval = 0.3, doubleTapWindow: TimeInterval = 0.4) {
        self.holdThreshold = holdThreshold
        self.doubleTapWindow = doubleTapWindow
    }

    public var isRecording: Bool {
        mode == .pressed || mode == .awaitingSecondTap || mode == .handsFree
    }

    public mutating func hotkeyDown(at t: TimeInterval) -> [DictationAction] {
        switch mode {
        case .idle:
            mode = .pressed
            pressTime = t
            return [.startRecording]
        case .awaitingSecondTap:
            mode = .handsFree
            return [.enterHandsFree]
        case .handsFree:
            mode = .idle
            return [.finishRecording]
        case .pressed, .suppressed:
            return []
        }
    }

    public mutating func hotkeyUp(at t: TimeInterval) -> [DictationAction] {
        switch mode {
        case .pressed:
            if t - pressTime >= holdThreshold {
                mode = .idle
                return [.finishRecording]
            }
            mode = .awaitingSecondTap
            tapReleaseTime = t
            return [.scheduleTapTimeout(doubleTapWindow)]
        case .suppressed:
            mode = .idle
            return []
        case .idle, .awaitingSecondTap, .handsFree:
            return []
        }
    }

    /// A single short tap with no follow-up: too short to hold speech, so discard it.
    public mutating func tapTimeout(at t: TimeInterval) -> [DictationAction] {
        guard mode == .awaitingSecondTap, t - tapReleaseTime >= doubleTapWindow - 0.01 else { return [] }
        mode = .idle
        return [.cancelRecording]
    }

    /// Another key was pressed. Returns the actions and whether to swallow the key event.
    public mutating func otherKeyDown(isSpace: Bool, at t: TimeInterval) -> (actions: [DictationAction], swallow: Bool) {
        switch mode {
        case .pressed:
            if isSpace {
                // Hotkey + Space locks recording on, like a double tap.
                mode = .handsFree
                return ([.enterHandsFree], true)
            }
            // fn + arrow, fn + delete, fn + F-keys and so on: the user wants the combo, not dictation.
            mode = .suppressed
            return ([.cancelRecording], false)
        case .awaitingSecondTap:
            mode = .idle
            return ([.cancelRecording], false)
        case .idle, .handsFree, .suppressed:
            return ([], false)
        }
    }

    /// Escape cancels any recording in progress. Returns the actions and whether to swallow Escape.
    /// Otherwise Escape belongs to the app in front, also while Undo is on screen: whoever hits it
    /// by accident often meant it for that app and presses it again, and must not lose Undo that way.
    public mutating func escape() -> (actions: [DictationAction], swallow: Bool) {
        switch mode {
        case .pressed:
            mode = .suppressed
            return ([.cancelWithUndo], true)
        case .handsFree:
            mode = .idle
            return ([.cancelWithUndo], true)
        case .awaitingSecondTap:
            mode = .idle
            return ([.cancelRecording], true)
        case .idle, .suppressed:
            return ([], false)
        }
    }

    /// Used when recording stops for reasons outside the hotkey (errors, the overlay's stop button).
    public mutating func reset() {
        mode = .idle
    }
}
