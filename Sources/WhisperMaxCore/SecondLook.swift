import Foundation

/// A second look at a dictation by a small language model on this Mac: which unsure words were probably
/// misheard, and what the speaker took back. This is everything around the model: whether a look is worth
/// it, what the model is shown, and which of the changes it answers with are safe to make.
public enum SecondLook {
    /// A word as the speech model wrote it, and how likely it thought that was.
    public struct Word: Sendable, Equatable {
        public var text: String, sure: Float
        public init(_ text: String, sure: Float = 1) { (self.text, self.sure) = (text, sure) }
    }

    /// The text in stretches of whole sentences, as long as the model learned on.
    public static func stretches(of words: [Word], most: Int = 380) -> [Range<Int>] {
        var out: [Range<Int>] = [], from = 0, size = 0, sentence = 0
        for (i, word) in words.enumerated() {
            size += word.text.count + 1
            if size > most, sentence > from {
                out.append(from..<sentence)
                from = sentence; size = words[from...i].reduce(0) { $0 + $1.text.count + 1 }
            }
            if let last = word.text.last(where: { !"\"')".contains($0) }), ".?!".contains(last) { sentence = i + 1 }
            else if size > most * 3 / 2 { out.append(from..<(i + 1)); from = i + 1; size = 0; sentence = 0 }
        }
        if from < words.count { out.append(from..<words.count) }
        return out
    }

    /// Only a doubted word or a sign of a changed mind makes a look worth it.
    /// `surest`: a word only counts as doubted below this certainty; above it nothing would be changed anyway.
    public static func isWorthIt(_ words: ArraySlice<Word>, surest: Float = 0.9) -> Bool {
        words.contains { isDoubted($0) && $0.sure < surest } || hasSign(words.map(\.text).joined(separator: " "))
    }

    /// What the model reads: "Can someone review my dock{?} today?"
    public static func prompt(_ words: ArraySlice<Word>) -> String {
        "Misheard? " + words.map { word in
            guard isDoubted(word) else { return word.text }
            let end = word.text.lastIndex { !".,?!;:".contains($0) }.map { word.text.index(after: $0) } ?? word.text.startIndex
            return word.text[..<end] + "{?}" + word.text[end...]
        }.joined(separator: " ") + "\n->"
    }

    /// The words with the model's answer ("dock = doc; at noon, no wait, = ") carried out, as far as it is safe.
    /// The word list that keeps answers honest: no made-up words, no swapping one name or rare word for another.
    nonisolated(unsafe) public static var known: MadeUpWords? = MadeUpWords.bundled

    public static func apply(_ answer: String, to words: [Word], likeness least: Float = 0.4, surest: Float = 1.1) -> [Word] {
        guard answer != "ok" else { return words }
        var changes: [(range: Range<Int>, new: [String], old: String)] = []
        let bare = words.map { Self.bare($0.text) }
        for part in answer.components(separatedBy: ";") {
            guard let sign = part.range(of: " =") else { continue }
            let old = part[..<sign.lowerBound].trimmingCharacters(in: .whitespaces), new = part[sign.upperBound...].trimmingCharacters(in: .whitespaces)
            guard let range = find(old, in: bare, words) , !changes.contains(where: { $0.range.overlaps(range) }) else { continue }
            changes.append((range, new.split(separator: " ").map(String.init), old))
        }
        // What the taken-back stretches say: a value may change only to one that was said there.
        let takenBack = Set(changes.filter { $0.new.isEmpty || $0.range.count > 3 }.flatMap { bare[$0.range] })
        changes = changes.filter { change in
            let o = words[change.range].map(\.text).joined(separator: " "), n = change.new.joined(separator: " ")
            if change.new.isEmpty { return isTakenBack(change.range, o, bare) }
            if change.range.count > change.new.count + 2 { return hasSign(o) && change.new.allSatisfy { w in bare.contains(Self.bare(w)) } }
            if !takenBack.isEmpty, change.new.allSatisfy({ takenBack.contains(Self.bare($0)) }) { return true }
            guard !(o + n).contains(where: \.isNumber), !isStyle(o, n), words[change.range].contains(where: { $0.sure < surest }) else { return false }
            return likeness(o, n) >= least && isLearnable(old: Array(words[change.range]), new: change.new, opens: change.range.lowerBound == 0 || words[change.range.lowerBound - 1].text.last.map { ".?!".contains($0) } == true)
        }
        var out = words
        for change in changes.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let old = out[change.range], first = change.range.lowerBound
            let opens = first == 0 || out[first - 1].text.last.map { ".?!".contains($0) } == true
            guard var new = Optional(change.new), !new.isEmpty else {
                out.removeSubrange(change.range)
                if opens, first < out.count { out[first].text = out[first].text.prefix(1).uppercased() + out[first].text.dropFirst() }
                // "at noon, no wait, at one.": the marks go with the words, but a sentence still has to end.
                else if first == out.count, first > 0, let mark = old.last?.text.last, ".?!".contains(mark) { out[first - 1].text = out[first - 1].text.trimmingCharacters(in: CharacterSet(charactersIn: ",;:-")) + (".?!".contains(out[first - 1].text.last ?? " ") ? "" : String(mark)) }
                continue
            }
            let marks = old.last!.text.reversed().prefix { ".,?!;:".contains($0) }.reversed()
            new[new.count - 1] = new[new.count - 1].trimmingCharacters(in: CharacterSet(charactersIn: ".,?!;:")) + String(marks)
            if opens { new[0] = new[0].prefix(1).uppercased() + new[0].dropFirst() }
            out.replaceSubrange(change.range, with: new.map { Word($0) })
        }
        return out
    }

    // MARK: What is safe

    /// The same rules that kept the lessons honest: what the words around cannot settle is left as it was heard.
    static func isLearnable(old: [Word], new: [String], opens: Bool) -> Bool {
        let o = old.map(\.text), n = new
        // "defence" for "defense": a spelling, not a mishearing.
        if spelling(o.joined(separator: " ")) == spelling(n.joined(separator: " ")) { return false }
        guard let known else { return true }
        let bare = { (w: String) in w.filter { $0.isLetter } }
        // Only words that exist may come in.
        if n.contains(where: { !bare($0).isEmpty && !known.knows(bare($0)) }) { return false }
        // One name for another ("Arik" for "Aris"): capitals on both sides, not just at the start of a sentence.
        let named = o.enumerated().contains { i, w in w.first?.isUppercase == true && !(i == 0 && opens) }
        if named, n.contains(where: { $0.first?.isUppercase == true }) { return false }
        // One rare word for another.
        let rare = { (w: String) in !bare(w).isEmpty && !known.isCommon(bare(w)) }
        if o.allSatisfy({ known.knows(bare($0)) || bare($0).isEmpty }), o.contains(where: rare), n.contains(where: rare) { return false }
        return true
    }

    private static func spelling(_ s: String) -> String {
        var s = s.lowercased().filter { $0.isLetter || $0 == " " }
        for (a, b) in [("our", "or"), ("isation", "ization"), ("ise", "ize"), ("yse", "yze"), ("ence", "ense"), ("ogue", "og"), ("tre", "ter"), ("ll", "l"), ("ae", "e")] { s = s.replacingOccurrences(of: a, with: b) }
        return s
    }

    static func isDoubted(_ word: Word) -> Bool { word.sure < 0.9 && word.text.contains(where: \.isLetter) }

    private static let signs = Rewrite.regex(#"\b(?:actually|sorry|wait|no|nope|scratch|strike|rephrase|let me|i mean|i meant|should be|make that|make it|correction|rather|never ?mind|oops|instead|forget|hold on|hang on|take that back|again|fix that|wrong|my bad|misspoke|on second|you know what|change)\b"#)
    static func hasSign(_ text: String) -> Bool { signs.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil }

    /// Words may go when they say that something is taken back, or when what follows starts the same way again.
    private static func isTakenBack(_ range: Range<Int>, _ text: String, _ bare: [String]) -> Bool {
        if range.count < bare.count, hasSign(text) { return true }
        let after = bare[range.upperBound...].prefix(range.count + 1)
        return after.first == bare[range.lowerBound] || range.count > 1 && after.starts(with: bare[range].prefix(2))
    }

    /// Where the words are; a long stretch is named by its first and last words: "I think we ... no wait,".
    private static func find(_ old: String, in bare: [String], _ words: [Word]) -> Range<Int>? {
        func place(_ name: [String], from: Int) -> [Int] {
            guard !name.isEmpty, from + name.count <= bare.count else { return [] }
            return (from...(bare.count - name.count)).filter { bare[$0..<($0 + name.count)].elementsEqual(name) }
        }
        let parts = old.components(separatedBy: " ... ").map { $0.split(separator: " ").map { Self.bare(String($0)) } }
        guard parts.count <= 2, let head = parts.first else { return nil }
        let starts = place(head, from: 0)
        if parts.count == 2 {
            guard let start = starts.first, let end = place(parts[1], from: start + head.count).first else { return nil }
            return start..<(end + parts[1].count)
        }
        // Said several times: the one that was least sure.
        return starts.min { a, b in words[a..<(a + head.count)].map(\.sure).min()! < words[b..<(b + head.count)].map(\.sure).min()! }.map { $0..<($0 + head.count) }
    }

    private static func bare(_ word: String) -> String { String(word.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// "okay" for "OK", "they are" for "they're": how it is written, not what was heard.
    private static func isStyle(_ a: String, _ b: String) -> Bool {
        func plain(_ s: String) -> String {
            var s = s.lowercased().replacingOccurrences(of: "okay", with: "ok").replacingOccurrences(of: "alright", with: "all right").replacingOccurrences(of: "n't", with: " not")
            for (short, long) in [("'re", " are"), ("'s", " is"), ("'ve", " have"), ("'ll", " will"), ("'m", " am"), ("'d", " would")] { s = s.replacingOccurrences(of: short, with: long) }
            return bare(s)
        }
        return plain(a) == plain(b)
    }

    static func likeness(_ a: String, _ b: String) -> Float { MadeUpWords.likeness(a, b) }
}
