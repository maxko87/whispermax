import Foundation

/// A long dictation is transcribed in pieces while the user is still talking. This keeps them in
/// order, along with the audio of any piece that failed, so that it can be tried again at the end:
/// one failed pass must not cost the user the rest of a long dictation, or drop words silently.
public struct DictationPieces: Sendable {
    private enum Piece: Sendable {
        case text(String)
        case failed([Float])
    }

    private var pieces: [Piece] = []

    public init() {}

    public mutating func add(_ text: String) { pieces.append(.text(text)) }
    /// The text of every piece so far, or nil while one of them still needs another try.
    public var texts: [String]? {
        var out: [String] = []
        for piece in pieces {
            guard case .text(let text) = piece else { return nil }
            out.append(text)
        }
        return out
    }
    public mutating func addFailed(_ audio: [Float]) { pieces.append(.failed(audio)) }

    /// The text of every piece in order, ending with `ready`, the text of what came after the last
    /// piece if that is known already, or else with `rest`, its audio (nil if it holds no speech).
    /// `complete` is false if any audio could not be transcribed.
    public func finish(ready: String? = nil, rest: [Float]?, transcribe: ([Float]) async throws -> String) async -> (texts: [String], complete: Bool) {
        var texts: [String] = []
        var complete = true
        for piece in pieces {
            switch piece {
            case .text(let text): texts.append(text)
            case .failed(let audio):
                if let text = try? await transcribe(audio) { texts.append(text) } else { complete = false }
            }
        }
        if let ready {
            texts.append(ready)
        } else if let rest {
            // Its first try, so it gets a second one too.
            if let text = try? await transcribe(rest) {
                texts.append(text)
            } else if let text = try? await transcribe(rest) {
                texts.append(text)
            } else {
                complete = false
            }
        }
        return (texts, complete)
    }
}
