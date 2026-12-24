import Foundation

/// Learns names and terms from the user's own fixes: when a dictation typed "Okeforce" and the text
/// now says "Okafor" in its place, "Okafor" is worth listening for from then on. Only a one-word fix
/// of up to three typed words, between words left as typed, that sounds like what was typed.
public enum LearnedWords {
    /// `typed`: what the last dictation typed. `now`: the text around the cursor in the same app, read
    /// at the next dictation. Returns the words the user put in place of misheard ones.
    public static func fixes(typed: String, now: String, isEveryday: (String) -> Bool) -> [String] {
        let a = words(typed), b = words(now)
        guard a.count >= 3, a.count <= 300, !b.isEmpty else { return [] }
        let x = a.map { $0.key }, y = b.map { $0.key }
        let n = x.count, m = y.count
        // Edit distance of the typed words against any stretch of the text (free start and end in it).
        var cost = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 1...n { cost[i][0] = i }
        for i in 1...n {
            for j in 1...m {
                cost[i][j] = min(cost[i - 1][j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1), cost[i - 1][j] + 1, cost[i][j - 1] + 1)
            }
        }
        guard var j = (0...m).min(by: { cost[n][$0] < cost[n][$1] }) else { return [] }
        // Walk back: which typed words matched which words of the text.
        var i = n, pairs: [(Int?, Int?)] = []
        while i > 0 {
            if j > 0, cost[i][j] == cost[i - 1][j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1) { pairs.append((i - 1, j - 1)); i -= 1; j -= 1 }
            else if cost[i][j] == cost[i - 1][j] + 1 { pairs.append((i - 1, nil)); i -= 1 }
            else { pairs.append((nil, j - 1)); j -= 1 }
        }
        pairs.reverse()
        let same = pairs.filter { p in p.0.map { a in p.1.map { x[a] == y[$0] } ?? false } ?? false }.count
        // Only when this is clearly the text that was typed, mostly as it was.
        guard same >= max(3, n * 6 / 10) else { return [] }
        var learned: [String] = []
        var k = 0
        func matched(_ p: (Int?, Int?)) -> Bool { if let a = p.0, let c = p.1 { return x[a] == y[c] }; return false }
        while k < pairs.count {
            guard !matched(pairs[k]) else { k += 1; continue }
            var end = k
            while end < pairs.count, !matched(pairs[end]) { end += 1 }
            let block = pairs[k..<end]
            let heard = block.compactMap(\.0), put = block.compactMap(\.1)
            if k > 0, end < pairs.count, (1...3).contains(heard.count), put.count == 1 {
                let fixed = b[put[0]].word, was = heard.map { a[$0].word }.joined(separator: " ")
                if fixed.lowercased() != was.lowercased().replacingOccurrences(of: " ", with: ""),
                   ContextTerms.isWorthListeningFor(fixed, isEveryday: isEveryday),
                   MadeUpWords.likeness(was, fixed) >= 0.5 {
                    learned.append(fixed)
                }
            }
            k = end
        }
        return learned
    }

    /// Words with the punctuation around them taken off, and how they compare (lower case).
    private static func words(_ text: String) -> [(word: String, key: String)] {
        text.split(whereSeparator: \.isWhitespace).compactMap { piece in
            let word = piece.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’()[]{},;:!?.").union(.whitespaces))
            return word.isEmpty ? nil : (word, word.lowercased())
        }
    }
}
