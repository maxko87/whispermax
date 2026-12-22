import Foundation

/// What transcribing a recording came to.
public enum Transcript: Equatable, Sendable {
    case text(String)
    /// There is nothing to type. Holds what to tell the user about it.
    case nothing(String)
}

/// A dictation cancelled with Escape or the X, which may have been an accident. It is transcribed
/// right away like any other, but not typed: the text only goes to the recent dictations, unless
/// the user clicks Undo while that is on screen.
/// Pure state; each step returns what the controller should do.
public struct CancelledDictation: Sendable {
    /// How long Undo stays on screen.
    public static let undoSeconds: TimeInterval = 10

    public enum Action: Equatable, Sendable {
        /// Keep the text in the recent dictations, marked as cancelled.
        case save(String)
        /// Type the text, like a dictation that was never cancelled.
        case type(String)
        /// Undo was clicked before the text was ready, so show that it is on its way.
        case showTranscribing
        case say(String)
    }

    private var transcript: Transcript?
    private var undone = false

    public init() {}

    /// Whether a recording holds enough to offer it back. Anything shorter is a slip of the finger.
    public static func isWorthKeeping(_ summary: AudioAnalysis.Summary) -> Bool {
        summary.duration >= 0.7 && AudioAnalysis.hasSpeech(summary)
    }

    /// The text is saved first either way, so it can't get lost.
    public mutating func transcribed(_ transcript: Transcript) -> [Action] {
        self.transcript = transcript
        switch transcript {
        case .text(let text): return undone ? [.save(text), .type(text)] : [.save(text)]
        case .nothing(let why): return undone ? [.say(why)] : []
        }
    }

    public mutating func undo() -> [Action] {
        guard !undone else { return [] }
        undone = true
        switch transcript {
        case nil: return [.showTranscribing]
        case .text(let text)?: return [.type(text)]
        case .nothing(let why)?: return [.say(why)]
        }
    }
}
