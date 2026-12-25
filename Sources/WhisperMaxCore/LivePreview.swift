import Foundation

/// The words shown above the pill while the user is still talking. Pure helpers; the controller runs
/// the passes. The preview never changes what is typed: the final pass at release does that.
public enum LivePreview {
    /// While the user talks, transcribe what was said so far about this often. A pass over the
    /// last 20 seconds takes about 0.1 s on the Neural Engine, and stands in for a keep-warm pass.
    public static let refreshSeconds = 0.6
    /// Don't start a pass for less new audio than this.
    public static let minimumNewSeconds = 0.3
    /// About three lines of the preview box; older words scroll off the top.
    public static let maxCharacters = 200

    /// The text to show for the finished pieces of a long dictation plus the newest pass over what
    /// came after them, or nil to keep showing the previous text: while a piece is still being
    /// transcribed, or one failed, part of the dictation would be missing.
    public static func text(pieces: [String]?, piecesPending: Int, latest: String) -> String? {
        guard piecesPending == 0, let pieces else { return nil }
        let text = TextCleanup.join(pieces + [latest])
        return text.isEmpty ? nil : text
    }

    /// The end of `text`, at most `limit` characters, starting at a word with "…" in front.
    public static func tail(_ text: String, limit: Int = maxCharacters) -> String {
        guard text.count > limit else { return text }
        let start = text.index(text.endIndex, offsetBy: -limit)
        let end = text[start...]
        // Already at the start of a word.
        if text[text.index(before: start)] == " " { return "…" + end }
        guard let space = end.firstIndex(of: " ") else { return "…" + end }
        return "…" + end[end.index(after: space)...]
    }
}
