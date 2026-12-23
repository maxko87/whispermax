import Foundation

/// Part of "Clean up what I say": decides whether a spoken "like" is only a filler ("make the button,
/// like, full width") or means something ("looks like rain", "tools like Docker").
///
/// It looks at the few words on each side and adds up weights learned from about 7,000 examples; see
/// bench/fillers. It takes a few microseconds and can only take the word away.
enum FillerLike {
    /// How sure it has to be before the word goes, and below what it stays no matter what the rules say.
    static let certainty = 0.7, meant = 0.1

    /// Takes out the "like"s that are surely filler. The ones that surely are not come back as
    /// "\u{6}" so that no later rule touches them; `restore` puts them back.
    static func drop(_ text: String) -> String {
        guard text.range(of: "like", options: .caseInsensitive) != nil else { return text }
        var out = text, from = 0
        for _ in 0..<12 {
            let tokens = split(out)
            guard let i = tokens.indices.first(where: { $0 >= from && tokens[$0].text.lowercased() == "like" }) else { break }
            from = i + 1
            let p = quotes(tokens, i) ? 0 : chance(tokens.map(\.text), i)
            if p >= certainty {
                out = without(i, tokens, out)
                from = max(0, i - 1)
            } else if p < meant, tokens[i].text == "like" {
                out.replaceSubrange(tokens[i].range, with: "\u{6}")
            }
        }
        return out
    }

    /// "He was like, no way" and "like yours": the word carries meaning there, and the examples it
    /// learned from have too few of them.
    private static func quotes(_ t: [Token], _ i: Int) -> Bool {
        let before = i > 0 ? t[i - 1].text.lowercased() : "", after = i + 1 < t.count ? t[i + 1].text.lowercased() : ""
        let says: Set<String> = ["was", "were", "is", "are", "am", "i'm", "he's", "she's", "they're", "we're", "be", "being", "all", "just"]
        let thing: Set<String> = ["me", "him", "them", "us", "mine", "yours", "hers", "ours", "theirs", "this", "that", "these", "those"]
        let compares: Set<String> = ["(", "behave", "behaves", "behaved", "act", "acts", "acted", "work", "works", "worked", "look", "looks", "looked", "sound", "sounds", "sounded", "feel", "feels", "felt", "seem", "seems", "seemed"]
        if before == "like" || after == "like" { return true }      // "do you like like him"
        // "Tell me what you wish you knew. Like a boring problem people will pay for": such as.
        if t[i].text == "Like", ["a", "an", "every", "my", "your"].contains(after) { return true }
        if before != ",", after == "to" || compares.contains(before) { return true }
        return after == "," && says.contains(before) || (before != "," && thing.contains(after)) && !["at", "for", "by", "on", "from", "until", "and", "but", "or", "so"].contains(before)
    }

    static func restore(_ text: String) -> String { text.replacingOccurrences(of: "\u{6}", with: "like") }

    // MARK: Taking the word out

    private static let restart: Set<String> = ["the", "a", "an", "my", "your", "our", "his", "her", "their", "this", "that", "these", "those", "i", "we", "he", "she", "they", "it", "before", "after", "at", "in", "on", "because", "please"]
    private static let joining: Set<String> = ["and", "but", "or", "so", "because", "that", "if", "when", "then", "to", "of", "for", "with", "in", "on", "at", "the", "a", "an", "my", "your", "our", "is", "are", "was", "were", "be", "been", "it's", "that's", "he's", "she's", "we're", "they're", "i'm", "you're", "just", "really", "not", "can", "could", "should", "would", "will", "you"]

    private static func without(_ i: Int, _ t: [Token], _ text: String) -> String {
        let before = i > 0 ? t[i - 1].text : "", after = i + 1 < t.count ? t[i + 1].text : ""
        var start = t[i].range.lowerBound, end = t[i].range.upperBound, middle = ""
        let next = after == "," ? i + 2 : i + 1
        guard next < t.count else { return text }
        if after == "," { end = t[i + 1].range.upperBound }
        if before == "," {
            // The commas were the filler's own: one stays only where a new clause starts.
            start = t[i - 1].range.lowerBound
            let word = i > 1 ? t[i - 2].text.lowercased() : ""
            middle = !joining.contains(word) && (after != "," || restart.contains(t[next].text.lowercased())) ? "," : ""
        }
        while end < text.endIndex, text[end] == " " { end = text.index(after: end) }
        while start > text.startIndex, text[text.index(before: start)] == " " { start = text.index(before: start) }
        let opens = start == text.startIndex || ".!?\n".contains(text[text.index(before: start)])
        let rest = text[end...]
        return text[..<start] + middle + (start == text.startIndex ? "" : " ") + (opens ? rest.prefix(1).uppercased() + rest.dropFirst() : String(rest))
    }

    // MARK: The signs

    struct Token { let text: String, range: Range<String.Index> }

    /// Words and single marks.
    static func split(_ text: String) -> [Token] {
        var out: [Token] = [], i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c.isWhitespace { i = text.index(after: i); continue }
            var j = text.index(after: i)
            if part(c) { while j < text.endIndex, part(text[j]) { j = text.index(after: j) } }
            out.append(Token(text: String(text[i..<j]), range: i..<j))
            i = j
        }
        return out
    }

    private static func part(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber || c == "'") }

    static func chance(_ a: [String], _ i: Int) -> Double {
        func at(_ j: Int) -> String { a.indices.contains(j) ? a[j] : "|" }
        let lc = at(i - 1) == "," ? 1 : 0, rc = at(i + 1) == "," ? 1 : 0
        let p = [at(i - 1 - lc), at(i - 2 - lc), at(i - 3 - lc)], n = [at(i + 1 + rc), at(i + 2 + rc)]
        let P = p.map(kind), N = n.map(kind), c = "c\(lc)\(rc)"
        let signs = [c, "P\(P[0])", "N\(N[0])", "PN\(P[0])|\(N[0])", "PP\(P[1])|\(P[0])", "NN\(N[0])|\(N[1])", "PNN\(P[0])|\(N[0])|\(N[1])", "PPN\(P[1])|\(P[0])|\(N[0])",
                     "\(c)P\(P[0])", "\(c)N\(N[0])", "p2\(P[1])", "n2\(N[1])", "p3\(P[2])", "p=\(p[0].lowercased())", "p2=\(p[1].lowercased())", "p3=\(p[2].lowercased())",
                     "n=\(n[0].lowercased())", "n2=\(n[1].lowercased())", "cap\(a[i].hasPrefix("L") ? 1 : 0)"]
        let sum = signs.reduce(bias) { $0 + (weights[$1] ?? 0) }
        return 1 / (1 + exp(-sum))
    }

    private static let weights: [String: Double] = {
        var w: [String: Double] = [:]
        for line in learned.split(separator: "\n") {
            guard let tab = line.lastIndex(of: "\t"), let v = Double(line[line.index(after: tab)...]) else { continue }
            w[String(line[..<tab])] = v
        }
        return w
    }()

    private static let endings = ["ing", "ed", "ly", "er", "est", "tion", "al", "ous", "ful", "ive", "able", "ible", "ic", "y", "s"]

    static func kind(_ word: String) -> String {
        let l = word.lowercased()
        if let k = kinds[l] { return k }
        guard let first = l.first else { return "other" }
        if first.isNumber { return "digit" }
        if !first.isLetter { return "mark" + l }
        let capital = word.first!.isUppercase
        for e in endings where l.hasSuffix(e) && l.count > e.count + 2 { return "-" + e + (capital ? "^" : "") }
        return capital ? "^" : "other"
    }

    private static let kinds: [String: String] = {
        var k: [String: String] = [:]
        for (name, words) in [
            ("det", "the a an this that these those my your our his her their its some any each every no all both another"),
            ("pro", "i you we he she it they me him us them who someone anyone everyone nobody people"),
            ("pro2", "i'm you're we're he's she's it's they're i've we've i'd i'll we'll that's there's"),
            ("be", "is are was were be been being am isn't aren't wasn't 's"),
            ("aux", "do does did don't doesn't didn't can could would should will might may must shall can't couldn't won't wouldn't shouldn't has have had having"),
            ("look", "look looks looked looking feel feels felt feeling sound sounds sounded sounding seem seems seemed seeming taste tastes smell smells act acts acting behave treat treats treated just more much less something anything nothing things stuff kind sort bit exactly"),
            ("prep", "in on at of for from to with by about into over under after before through during without between against per near until since"),
            ("conj", "and or but so because if when while that which where as than though although"),
            ("num", "one two three four five six seven eight nine ten twenty thirty hundred"),
            ("neg", "not never"),
            ("adv", "really very pretty so too totally super completely literally actually just only even still already basically maybe probably"),
            ("wh", "what how why where when who which"),
            ("time", "monday tuesday wednesday thursday friday saturday sunday today tomorrow tonight yesterday"),
        ] { for w in words.split(separator: " ") where k[String(w)] == nil { k[String(w)] = name } }
        return k
    }()
}
