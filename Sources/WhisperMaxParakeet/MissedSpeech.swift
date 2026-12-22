import Foundation

/// Finds stretches of a recording where there is sound but the model wrote no words, and works
/// out what a second listen adds there. Used for Parakeet v2.
///
/// Parakeet hears at most 15 seconds at a time. In longer recordings, and sometimes in short ones,
/// it skips a word, a whole phrase or everything after a pause. FluidAudio can look for such holes
/// itself in long recordings, but it listens up to five times, one after another, to each hole of
/// 1.5 seconds or more. Parakeet v2 leaves "uh" and "um" out, so someone who hesitates sets that off
/// on speech that is complete, and the text takes twice as long. One short listen finds the same
/// words. FluidAudio also doesn't check what comes after the last word with v2, so a lost final
/// sentence stayed lost.
enum MissedSpeech {
    /// A bit of text as the model writes it: a word (with a space in front), the rest of a word, or
    /// a punctuation mark. Times are in seconds.
    struct Piece: Equatable, Sendable {
        var text: String
        var start: Double
        var end: Double
        var confidence: Float

        var isMark: Bool {
            let bare = text.trimmingCharacters(in: .whitespaces)
            return !bare.isEmpty && bare.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0) }
        }
        var startsWord: Bool { text.hasPrefix(" ") && !isMark }
        /// Ends a phrase, unlike "$" or an apostrophe.
        var isClosingMark: Bool { isMark && ".,?!:;…".contains(text.trimmingCharacters(in: .whitespaces)) }
    }

    /// A stretch without words right before `pieces[index]` (or after the last piece).
    struct Hole: Hashable, Sendable {
        var index: Int
        var start: Double
        var end: Double
        var soundSeconds: Double
    }

    /// The model's own time step.
    static let step = 0.08
    static let sampleRate = 16_000.0
    static let minimumSeconds = 0.5
    /// Before the first word, after the last one and in front of a punctuation mark, a short hole is normal.
    static let longSeconds = 1.5
    static let minimumSound = 0.5
    /// This much sound without a word is more than a hesitation, so it is worth more than one try.
    static let suspiciousSound = 2.0
    /// Below this, the second listen is guessing at noise.
    static let minimumConfidence: Float = 0.7

    /// The samples to listen to again, at most `limit` at a time: the hole and a little around it.
    /// Usually one try. Whether the model hears a phrase or skips it depends on where exactly the
    /// audio starts, hence the uneven values. A hole longer than `limit` also gets a try at its end.
    static func tries(for hole: Hole, count: Int, limit: Int) -> [Range<Int>] {
        func range(from start: Double, to end: Double) -> Range<Int> {
            // On the model's own time grid: a start in between can make it hear less.
            let first = min(count, max(0, Int((start / step + 0.001).rounded(.down)) * Int(step * sampleRate)))
            return first..<max(first, min(count, first + limit, Int((end * sampleRate).rounded())))
        }
        let pads = hole.soundSeconds >= suspiciousSound ? [0.8, 0.24, 1.04] : [0.8]
        var tries = pads.map { range(from: hole.start - $0, to: hole.end + $0) }
        let half = Double(limit) / sampleRate / 2
        if hole.end - hole.start > half * 2 { tries.append(range(from: hole.end - half, to: hole.end + 0.8)) }
        return tries
    }

    /// Which steps of the recording are louder than its background. The limit follows the
    /// recording's own level, so quiet and whispered speech counts too.
    static func soundSteps(_ audio: [Float]) -> [Bool] {
        let length = Int(step * sampleRate)
        let levels: [Float] = stride(from: 0, to: audio.count - length + 1, by: length).map { start in
            var sum: Float = 0
            for i in start..<start + length { sum += audio[i] * audio[i] }
            return (sum / Float(length)).squareRoot()
        }
        let sorted = levels.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return levels.map { _ in false } }
        let limit = min(0.008, max(0.0005, sorted[sorted.count * 3 / 4] * 0.3))
        return levels.map { $0 > limit }
    }

    static func holes(in pieces: [Piece], sound: [Bool]) -> [Hole] {
        guard !pieces.isEmpty else { return [] }
        return (0...pieces.count).compactMap { index in
            let next = index < pieces.count ? pieces[index].start : Double(sound.count) * step
            var start = 0.0
            if index > 0 {
                // A piece without a length of its own is given the start of the next one as its end.
                let last = pieces[index - 1]
                start = last.end < next ? last.end : last.start + step
            }
            let isEdge = index == 0 || index == pieces.count || pieces[index].isMark
            guard next - start >= (isEdge ? longSeconds : minimumSeconds) - step / 2, canInsert(before: index, in: pieces) else { return nil }
            let steps = max(0, Int((start / step).rounded()))..<max(0, min(sound.count, Int((next / step).rounded())))
            let seconds = steps.isEmpty ? 0 : Double(sound[steps].filter { $0 }.count) * step
            guard seconds >= minimumSound else { return nil }
            return Hole(index: index, start: start, end: next, soundSeconds: seconds)
        }
    }

    /// False inside a word ("nineteen ... ninety" written as "1990"). A comma or full stop after a
    /// long hole belongs to the phrase that was lost, so words can go before it.
    private static func canInsert(before index: Int, in pieces: [Piece]) -> Bool {
        guard index < pieces.count, index > 0 else { return true }
        if pieces[index].startsWord { return true }
        guard pieces[index].isClosingMark else { return false }
        return pieces[index...].first { !$0.isMark }?.startsWord ?? true
    }

    /// The words `heard` in the second listen that belong in the hole: none that `pieces` already
    /// has next to it, and none at all if the model was unsure. `cutOff` says the audio stopped
    /// before the hole did, so the last word may be half a word.
    static func words(from heard: [Piece], in hole: Hole, of pieces: [Piece], cutOff: Bool) -> [Piece] {
        var words: [[Piece]] = []
        for piece in heard {
            if piece.startsWord { words.append([piece]) } else if !words.isEmpty { words[words.count - 1].append(piece) }
        }
        let isFirst = hole.index == 0, isLast = hole.index == pieces.count
        words = words.filter { word in
            let start = word[0].start
            return (isFirst || start > hole.start - step / 2) && (isLast || start < hole.end - step * 1.5)
        }
        if let last = words.last, cutOff || (!isLast && last.contains { !$0.isMark && $0.start > hole.end - step / 2 }) { words.removeLast() }

        func bare(_ word: some Sequence<Piece>) -> String {
            word.filter { !$0.isMark }.map(\.text).joined().trimmingCharacters(in: .whitespaces).lowercased()
        }
        // The word itself at almost the same time, or anything at exactly the same time, is the neighbor heard again.
        func repeats(_ word: [Piece], _ neighbor: (text: String, start: Double)) -> Bool {
            let apart = abs(word[0].start - neighbor.start)
            return apart < step * 2.5 || (apart < step * 6.5 && bare(word) == neighbor.text)
        }
        if let first = pieces[..<hole.index].lastIndex(where: \.startsWord) {
            let before = (bare(pieces[first..<hole.index]), pieces[first].start)
            while let word = words.first, repeats(word, before) { words.removeFirst() }
        }
        if let first = pieces[hole.index...].firstIndex(where: \.startsWord) {
            let end = pieces[(first + 1)...].firstIndex(where: \.startsWord) ?? pieces.count
            let after = (bare(pieces[first..<end]), pieces[first].start)
            while let word = words.last, repeats(word, after) { words.removeLast() }
        }
        var found = words.flatMap { $0 }
        if !isLast, pieces[hole.index].isClosingMark, found.last?.isClosingMark == true { found.removeLast() }
        guard !found.isEmpty, found.map(\.confidence).sorted()[found.count / 2] >= minimumConfidence else { return [] }
        return found
    }

    /// Puts the words that were found into the text, with capitals to suit: "gone. under the pot, By the
    /// steps" becomes "gone. Under the pot, by the steps".
    static func insert(_ words: [Piece], at index: Int, into pieces: inout [Piece]) {
        var words = words
        let isStart = index == 0 || pieces[..<index].last.map { $0.isMark && ".?!".contains($0.text.trimmingCharacters(in: .whitespaces)) } == true
        if isStart { words[0].text = changeFirstLetter(words[0].text) { $0.uppercased() } }
        if isStart, words.last?.isMark != true || words.last?.text.trimmingCharacters(in: .whitespaces) == ",",
           index < pieces.count, pieces[index].startsWord {
            let end = pieces[(index + 1)...].firstIndex { $0.startsWord || $0.isMark } ?? pieces.count
            let next = pieces[index..<end].map(\.text).joined().trimmingCharacters(in: .whitespaces)
            if small.contains(next.lowercased()) { pieces[index].text = changeFirstLetter(pieces[index].text) { $0.lowercased() } }
        }
        pieces.insert(contentsOf: words, at: index)
    }

    /// Words that only have a capital because they opened a sentence.
    private static let small: Set<String> = ["the", "a", "an", "and", "but", "or", "so", "by", "in", "on", "at", "to", "for", "of", "with", "from", "because", "when", "if", "that", "this", "it", "we", "you", "he", "she", "they", "is", "are", "was", "were", "then", "my", "your", "our", "his", "her", "their"]

    private static func changeFirstLetter(_ text: String, _ change: (Character) -> String) -> String {
        guard let i = text.firstIndex(where: \.isLetter), text[..<i].allSatisfy(\.isWhitespace) else { return text }
        return text[..<i] + change(text[i]) + text[text.index(after: i)...]
    }
}
