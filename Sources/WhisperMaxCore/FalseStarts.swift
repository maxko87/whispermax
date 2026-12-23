import Foundation

/// Part of "Clean up what I say": takes out the first try when someone starts over ("did you, did
/// you lock it", "I was going to, what if we wait"). Only unfinished words go: a repeat has to end
/// on a word that cannot end a thought, so "I know, I know" and "very, very" stay.
enum FalseStarts {
    private static let subject = "i|i'm|i'll|i've|i'd|we|we're|we'll|we've|we'd|you|you're|you'll|he|he's|she|she's|it|it's|they|they're|they'll|that's|there's"
    private static let helper = "can|could|should|would|will|do|did|does|is|are|was|were|have|has|am|might|must|gonna|going|want|wanted|need|needed|think|just|let's|let"
    private static let small = "the|a|an|my|your|our|his|her|their|to|in|on|at|for|of|with|from|by|about|into|and|but|or|if|when|because|what|where|who|how|why|which"
    private static let between = #"(?:\s*(?:,|-|–|—|\.\.\.|…)\s*|\s+(?:-|–|—)\s+)"#

    static func settle(_ text: String) -> String {
        // A filler between two copies is gone by now: "get, you know, get".
        var out = dropLongRepeats(TextCleanup.collapseRepeats(text))
        if hasRepeat(out) { out = dropRepeats(out) }
        // "we've we're going", "I've, I'm": two short forms of the same word never follow each other.
        out = Rewrite.sub(#"\b(i|we|you|they|he|she|it)'(?:ve|ll|d|re|m|s)"# + "(?:" + between + #"|\s+)(?=\1'(?:ve|ll|d|re|m|s)\s+[\w'])"#, out) { m in capital(from: m[1]) }
        // "It's still is still dripping"
        out = Rewrite.sub(#"\b(it|he|she|that|there|what|who)'s (still|just|not|always|really|also|now|actually|probably) is \2\b"#, "$1's $2", out)
        // "could you, could someone take a look"
        out = Rewrite.sub(#"\b((?:could|can|would|will|should) (?:you|we|i|they|he|she))"# + "(?:" + between + #"|\s+)(?=(?:could|can|would|will|should) (?:someone|somebody|anyone|you|we|i|they|he|she) (?!not\b)[\w']+)"#, out) { m in capital(from: m[1]) }
        out = Rewrite.sub(#"(^|[.!?,]\s+)i (?:kind|sort) of(?:[,.]|\.\.\.|…)\s+(?=i(?:'\w+)?\s)"#, out, fresh)
        // Begun, dropped, begun differently.
        let lead = #"(^|[.!?,]\s+|\b(?:and|but|so)\s+)"#
        let afresh = #"(?=(?:what if|can you|could you|let's|how about|maybe we|i (?:think|figured|guess|thought))\b)"#
        out = Rewrite.sub(lead + #"i was (?:going to|gonna|about to)(?:"# + between + #"|\s+)"# + afresh, out, fresh)
        out = Rewrite.sub(lead + #"i was (?:going to|gonna|about to)"# + between + #"(?=(?:do|did|are|would|should|will|could) (?:you|we|i|they)\b)"#, out, fresh)
        out = Rewrite.sub(lead + #"(?:i wanted to|i'm going to|we should|we could|can you|could you|let me|i think we|maybe we|do you|did you)"# + between + afresh, out, fresh)
        return heardWrong(out)
    }

    /// Four or more words said again right away are always a new start: "is it true that if we is it true
    /// that if we wait". After a full stop it is a sentence said twice, and stays.
    private static func dropLongRepeats(_ text: String) -> String {
        var words = text.split(separator: " ").map(String.init)
        guard words.count >= 9 else { return text }
        var bare = words.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        var dropped = false
        var i = 0
        while i + 8 <= words.count {
            let longest = min(14, (words.count - i) / 2)
            let n = stride(from: longest, through: 4, by: -1).first { n in
                bare[i] == bare[i + n] && bare[i..<(i + n)] == bare[(i + n)..<(i + 2 * n)]
                    && !words[i..<(i + n)].contains { $0.hasSuffix(".") || $0.hasSuffix("!") }
                    && i + 2 * n < words.count
                    && bare[i..<(i + n)].contains { $0.contains(where: \.isLetter) && !TextCleanup.spokenNumbers.contains($0) }
            }
            guard let n else { i += 1; continue }
            if words[i].first?.isUppercase == true { words[i + n] = words[i + n].prefix(1).uppercased() + words[i + n].dropFirst() }
            words.removeSubrange(i..<(i + n)); bare.removeSubrange(i..<(i + n))
            dropped = true
        }
        return dropped ? words.joined(separator: " ") : text
    }

    /// Whether a word comes back within four words of a comma, dash, dots or question mark. The rules
    /// below are slow to try everywhere, and most dictations have no such place.
    private static func hasRepeat(_ text: String) -> Bool {
        let words = text.split(separator: " ")
        let marks: Set<Character> = [",", "?", "-", "–", "—", "…"]
        let bare = words.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        for i in words.indices.dropLast() {
            guard let last = words[i].last, marks.contains(last) || words[i].hasSuffix("...") else {
                // "in—in" and "what...what" are one word to the split above.
                if words[i].contains(where: { "–—…".contains($0) }) || words[i].contains("...") { return true }
                continue
            }
            if bare[max(0, i - 4)...i].contains(bare[i + 1]) { return true }
        }
        return words.last.map { $0.contains(where: { "–—…".contains($0) }) } ?? false
    }

    private static func dropRepeats(_ text: String) -> String {
        var out = text
        // "I need to, I need to call", "in the - in the garage", "I, I think". In "if you can, you can
        // join" the second one belongs there.
        let open = "(?:" + subject + "|" + helper + "|" + small + ")"
        out = Rewrite.sub(#"(?<![\w'])(?:([\w']+)(\s+))?((?:"# + open + #"\s+(?:[\w']+\s+){0,2})?"# + open + ")" + between + #"(?=\3\s+[\w'$]+\s+[\w'$]+)"#, out) { m in
            let before = m[1].lowercased()
            if joins.contains(before) || pairs.contains(m[3].lowercased()) { return m[0] }
            return m[1] + m[2] + capital(from: m[3])
        }
        // Two to four words that cannot end a thought: "move the, move the budget", "it's still, it's still dripping".
        out = again(#"((?:[\w']+\s+){1,3}(?:the|a|an|my|your|our|his|their|of|so|still|really|keep|kept|always|never|already|probably|only|even|got|get|gave|took|put|made|make|sent|tried))"# + between, out)
        out = Rewrite.sub(#"\b(get|gets|getting|got)"# + between + #"(?=\1\s+[a-z]{3,}ed\b)|\blike"# + between + #"(?=like\s+(?:a|an|the|\d+)\b)"#, "", out)
        // Three or four words again, with the sentence going on: "keep your foot, keep your foot raised".
        // One or two are often meant ("thank you, thank you so much"), unless the break is a dash or dots.
        out = again(#"([\w']+(?:\s+[\w']+){2,3})"# + between, out)
        out = again(#"([\w']+(?:\s+[\w']+)?)(?:\s*(?:\.\.\.|…)\s*|\s*[–—]\s*|\s+-\s+)"#, out)
        out = again("((?:" + number + #")(?:\s+(?:hundred|thousand|million))?),\s+"#, out, then: #"\s+(?:and|hundred|thousand|million)\b"#)
        // The speech model hears a break as the end of a question: "it sounds less? less defensive".
        out = Rewrite.sub(#"\b([\w']+(?:\s+[\w']+){0,3})\?\s+(?=(\1)\s+[\w'$]+)"#, out) { m in
            m[2].first?.isLowercase == true ? capital(from: m[1]) : m[0]
        }
        out = Rewrite.sub(#"(^|[.!?]\s+)((?:did|do|does|can|could|should|would|will|are|is|was|were|have|has)\s+(?:i|you|we|he|she|it|they))\?\s+(?=\2\s+(?!really|actually|honestly|seriously)[\w']+\s+[\w']+)"#, "$1", out)
        return out
    }

    /// Drops the first of two copies that `pattern` describes (its first group and the break after it).
    private static func again(_ pattern: String, _ text: String, then: String = #"\s+[\w'$]+"#) -> String {
        Rewrite.sub(#"(?<![\w'])(?:([\w']+)(\s+))?"# + pattern + #"(?=\3"# + then + ")", text) { m in
            let word = m[3].lowercased()
            if joins.contains(m[1].lowercased()) || pairs.contains(word) || TextCleanup.deliberateDoubles.contains(word) { return m[0] }
            return m[1] + m[2] + capital(from: m[3])
        }
    }

    private static let number = "\\d+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety"

    /// The second copy takes over the capital of the first.
    private static func capital(from first: String) -> String { first.first?.isUppercase == true ? "\u{2}" : "" }

    /// Keeps what stood before the dropped start; a new sentence needs its capital again.
    private static func fresh(_ m: [String]) -> String { m[1] + (m[1].isEmpty || m[1].contains(where: { ".!?".contains($0) }) ? "\u{2}" : "") }

    /// After one of these the same words can follow the comma for good reason.
    private static let joins: Set<String> = ["if", "when", "whenever", "once", "where", "wherever", "whatever", "what", "as", "since", "unless", "until", "than", "how", "who", "because", "that"]
    /// Said twice on purpose, or the end of one thought and the start of the next ("don't worry about it, it works").
    private static let pairs: Set<String> = ["had", "is", "do", "you", "it", "her", "in", "on", "i do", "it is", "we are", "i am", "they are", "he is", "she is", "i have", "i did", "we did", "it was", "it does", "it did", "why", "what", "who", "how", "where", "when"]

    /// Words the speech model mixes up where the words around them leave no doubt.
    private static func heardWrong(_ text: String) -> String {
        var out = text
        // "my last get commit": nothing can be "get" after these.
        out = Rewrite.sub(#"\b(the|a|my|your|our|his|her|their|last|latest|previous|run|running|(?:last|past) (?:two|three|four|five|\d+)) get (commits?|repos?|repository|branch(?:es)?|diff|log|blame|history|hooks?|tags?|config|status|push|pull|clone|merge|commands?)\b"#, "$1 git $2", out)
        out = Rewrite.sub(#"\b([a-z0-9_-]+)\.([tj])'s\b"#, "$1.$2s", out)
        if Rewrite.matches(#"\b(?:messages?|e-?mails?|notifications?|inbox|unread|texts?|alerts?)\b"#, out) {
            out = Rewrite.sub(#"\b(mark(?:s|ed|ing)?(?: (?:it|them|this|that|these|those|all|everything|(?:the|all|my|all the|all my)(?: \w+){1,2}))? as) red\b"#, "$1 read", out)
        }
        return Rewrite.sub(#"\x{2}(.)"#, out) { $0[1].uppercased() }.replacingOccurrences(of: "\u{2}", with: "")
    }
}
