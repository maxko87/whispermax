import Foundation

/// Mends words that do not exist: when the speech model writes "idipotency" or "Okefore", the
/// closest-sounding real word or name is put in ("idempotency", "Okafor"). Only words the model
/// itself was unsure of, and only when one real word is clearly the closest, in sound and spelling.
///
/// The words come from `Resources/words.lzma`: about 290,000 words and names, of which the 130,000 more
/// common ones can be written. See `Resources/WORDS.md`.
public final class MadeUpWords: @unchecked Sendable {
    // Every known word, sorted, one after another, and where each starts.
    private var letters: [UInt8] = []
    private var starts: [UInt32] = [0]
    /// The words that can be written: which word, how common, and how it sounds.
    private var index: [UInt32] = []
    private var common: [Float] = []
    private var sounds: [UInt8] = []
    private var soundStarts: [UInt32] = [0]
    private var weights: [Float] = []
    private var cased: [UInt32: String] = [:]

    /// The list that comes with the app. Takes about 0.2 s to read, the first time.
    public static let bundled: MadeUpWords? = Bundle.main.url(forResource: "words", withExtension: "lzma")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { MadeUpWords(compressed: $0) }

    /// `compressed`: one word a line, each starting with how many letters it shares with the word before
    /// ("C" is two), then a digit for how common it is if it can be written, then its capitals if unusual.
    public init?(compressed: Data) {
        guard let plain = try? (compressed as NSData).decompressed(using: .lzma) as Data else { return nil }
        var word: [UInt8] = []
        plain.split(separator: 10).forEach { line in
            guard let first = line.first, first >= 65 else { return }
            word.removeLast(max(0, word.count - Int(first - 65)))
            var rest = line.dropFirst()
            while let c = rest.first, c >= 97 { word.append(c); rest = rest.dropFirst() }
            if let digit = rest.first, digit >= 48, digit < 58 {
                let sound = Self.sound(of: word)
                if !sound.isEmpty {
                    let place = UInt32(starts.count - 1)
                    index.append(place)
                    common.append(1.8 + 0.4 * Float(digit - 48))
                    sounds += sound
                    soundStarts.append(UInt32(sounds.count))
                    weights.append(Self.weight(sound))
                    if rest.count > 1 { cased[place] = String(decoding: rest.dropFirst(), as: UTF8.self) }
                }
            }
            letters += word
            starts.append(UInt32(letters.count))
        }
        guard starts.count > 1000 else { return nil }
    }

    /// `doubted`: the words the speech model was unsure of, in lower case without punctuation.
    public func repair(_ text: String, doubted: Set<String>) -> String {
        guard !doubted.isEmpty else { return text }
        return Rewrite.sub(#"(?<![\w@/.#:_'-])[a-z][a-z']{3,}[a-z](?![\w@/_-]|\.\w)"#, text) { m in
            doubted.contains(m[0].lowercased()) ? self.mend(m[0]) ?? m[0] : m[0]
        }
    }

    /// Whether this is a known word, or one with a usual ending or beginning (case and marks ignored).
    public func knows(_ word: String) -> Bool { isReal(Array(word.lowercased().utf8.filter { $0 >= 97 && $0 <= 122 })) }

    /// Whether this is a word people use every day.
    public func isCommon(_ word: String) -> Bool { isEveryday(Array(word.lowercased().utf8.filter { $0 >= 97 && $0 <= 122 })[...]) }

    /// A real word to put in place of this one, if it is made up and one is clearly the closest.
    func mend(_ written: String) -> String? {
        let ending = written.hasSuffix("'s") ? "'s" : "", word = String(written.dropLast(ending.count))
        // Capitals inside are an abbreviation or a name spelled on purpose: "NASA", "iPhone", but "O'Caffar" is neither.
        let inner = word.replacingOccurrences(of: "'", with: "").dropFirst(word.contains("'") ? 2 : 1)
        guard word.count >= 5, !inner.contains(where: \.isUppercase) else { return nil }
        let bytes = Array(word.lowercased().utf8.filter { $0 >= 97 && $0 <= 122 })
        guard !isReal(bytes) else { return nil }
        // Tuned on 32,000 sentences read aloud: right 8 times for each rare word it breaks.
        func score(_ c: Candidate) -> Float { c.sound + 0.5 * c.spelling - 0.03 * c.common }
        let found = near(bytes)
        // An Irish name that does not exist ("O'Caffar") is nearly always another name, misheard.
        guard let best = found.min(by: { score($0) < score($1) }), score(best) <= (word.lowercased().hasPrefix("o'") ? 0.24 : 0.2) else { return nil }
        let letters = Array(spelled(best.word))
        // Another word nearly as close, other than the same one with another ending: leave it.
        guard Self.sound(of: letters).first == Self.sound(of: bytes).first,
              !found.contains(where: { score($0) - score(best) < 0.06 && !spelled($0.word).starts(with: letters.prefix(4)) }) else { return nil }
        if let own = cased[best.word] { return own + ending }
        let plain = String(decoding: letters, as: UTF8.self)
        return (word.first!.isUppercase ? plain.prefix(1).uppercased() + plain.dropFirst() : plain) + ending
    }

    private func spelled(_ word: UInt32) -> ArraySlice<UInt8> { letters[Int(starts[Int(word)])..<Int(starts[Int(word) + 1])] }

    private func find(_ word: ArraySlice<UInt8>) -> Int? {
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high) / 2
            let other = letters[Int(starts[middle])..<Int(starts[middle + 1])]
            if other.elementsEqual(word) { return middle }
            if other.lexicographicallyPrecedes(word) { low = middle + 1 } else { high = middle }
        }
        return nil
    }

    private func isEveryday(_ word: ArraySlice<UInt8>) -> Bool {
        guard let place = find(word) else { return false }
        var low = 0, high = index.count
        while low < high { let middle = (low + high) / 2; if index[middle] < UInt32(place) { low = middle + 1 } else { high = middle } }
        return low < index.count && index[low] == UInt32(place) && common[low] >= 3.3
    }

    /// Known, or a known word with an ending or a beginning, or two everyday words run together.
    private func isReal(_ word: [UInt8]) -> Bool {
        if find(word[...]) != nil { return true }
        for ending in ["s", "es", "ed", "ing", "er", "ly", "d", "nt"] where word.count - ending.count >= 4 && word.suffix(ending.count).elementsEqual(ending.utf8) {
            if find(word.dropLast(ending.count)) != nil { return true }
        }
        for start in ["un", "re", "non", "pre", "sub", "mis", "co", "over", "anti"] where word.count - start.count >= 4 && word.starts(with: Array(start.utf8)) {
            if find(word.dropFirst(start.count)) != nil { return true }
        }
        guard word.count >= 6 else { return false }
        return (3...(word.count - 3)).contains { isEveryday(word[..<$0]) && isEveryday(word[$0...]) }
    }

    private struct Candidate { var word: UInt32, sound: Float, spelling: Float, common: Float }

    /// Every word that can be written and sounds something like this one.
    private func near(_ word: [UInt8]) -> [Candidate] {
        let sound = Self.sound(of: word), mine = Self.weight(sound), most: Float = 0.3
        guard !sound.isEmpty else { return [] }
        var found: [Candidate] = []
        var row = [Float](repeating: 0, count: 64), next = row
        sounds.withUnsafeBufferPointer { all in
            for i in 0..<index.count {
                let longer = max(mine, weights[i]), limit = most * longer
                let from = Int(soundStarts[i]), length = Int(soundStarts[i + 1]) - from
                guard abs(mine - weights[i]) <= limit, length < 60 else { continue }
                row[0] = 0
                for j in 0..<length { row[j + 1] = row[j] + Self.gap(all[from + j]) }
                var possible = true
                for a in sound {
                    next[0] = row[0] + Self.gap(a)
                    var least = next[0]
                    for j in 0..<length {
                        let b = all[from + j]
                        next[j + 1] = min(row[j] + Self.cost[Int(a) << 7 | Int(b)], row[j + 1] + Self.gap(a), next[j] + Self.gap(b))
                        least = min(least, next[j + 1])
                    }
                    if least > limit { possible = false; break }
                    swap(&row, &next)
                }
                guard possible, row[length] <= limit else { continue }
                found.append(.init(word: index[i], sound: row[length] / longer, spelling: Self.spelling(word, spelled(index[i])), common: common[i]))
            }
        }
        return found
    }

    /// Letters that differ, as a share of the longer word.
    private static func spelling(_ a: [UInt8], _ b: ArraySlice<UInt8>) -> Float {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var corner = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let value = min(corner + (x == y ? 0 : 1), row[j + 1] + 1, row[j] + 1)
                corner = row[j + 1]
                row[j + 1] = value
            }
        }
        return Float(row[b.count]) / Float(max(a.count, b.count))
    }

    // MARK: How words sound

    /// How alike two bits of text sound: 1 the same, 0 nothing in common.
    static func likeness(_ a: String, _ b: String) -> Float {
        func heard(_ s: String) -> [UInt8] { sound(of: s.lowercased().utf8.filter { (97...122).contains($0) }) }
        let a = heard(a), b = heard(b)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var row: [Float] = [0]
        for y in b { row.append(row.last! + gap(y)) }
        for x in a {
            var next = [row[0] + gap(x)]
            for (j, y) in b.enumerated() { next.append(min(row[j] + cost[Int(x) << 7 | Int(y)], row[j + 1] + gap(x), next[j] + gap(y))) }
            row = next
        }
        return max(0, 1 - row.last! / max(weight(a), weight(b)))
    }

    private static func isVowel(_ c: UInt8) -> Bool { c == 97 || c == 101 || c == 105 || c == 111 || c == 117 }
    private static func gap(_ c: UInt8) -> Float { isVowel(c) ? 0.5 : 1 }
    private static func weight(_ sound: [UInt8]) -> Float { sound.reduce(0) { $0 + gap($1) } }

    /// What hearing one sound for another costs: little between vowels and between near consonants.
    private static let cost: [Float] = {
        var table = [Float](repeating: 1, count: 128 * 128)
        let near: Set<String> = ["bp", "dt", "gk", "vf", "mn", "SC", "CJ", "sS", "Td", "Tt", "Tf", "wv", "lr", "Ts", "JS", "Jg", "ks"]
        for a in 0..<128 {
            for b in 0..<128 {
                let pair = String(UnicodeScalar(UInt8(a))) + String(UnicodeScalar(UInt8(b)))
                table[a << 7 | b] = a == b ? 0 : isVowel(UInt8(a)) && isVowel(UInt8(b)) ? 0.35 : near.contains(pair) || near.contains(String(pair.reversed())) ? 0.5 : 1
            }
        }
        return table
    }()

    private static let spellings: [(from: [UInt8], to: [UInt8])] = [
        ("tion", "shn"), ("sion", "shn"), ("cious", "shs"), ("tious", "shs"), ("ture", "cher"), ("ough", "o"), ("augh", "o"), ("eigh", "a"), ("igh", "i"),
        ("sch", "sk"), ("tch", "C"), ("ch", "C"), ("sh", "S"), ("ph", "f"), ("th", "T"), ("ck", "k"), ("gh", "g"), ("wh", "w"), ("qu", "kw"), ("dge", "J"), ("wr", "r"), ("mb", "m"),
    ].map { (Array($0.0.utf8), Array($0.1.utf8)) }

    /// A rough spelling of how a word sounds, one letter a sound: "okafor" and "okefour" both nearly "okafor".
    static func sound(of word: [UInt8]) -> [UInt8] {
        var s = word
        for (from, to) in spellings where s.count >= from.count {
            var i = 0
            while i + from.count <= s.count {
                if s[i] == from[0], s[i..<(i + from.count)].elementsEqual(from) { s.replaceSubrange(i..<(i + from.count), with: to); i += to.count } else { i += 1 }
            }
        }
        func c(_ x: String) -> UInt8 { x.utf8.first! }
        if s.starts(with: [107, 110]) { s.removeFirst() }                      // kn
        if s.starts(with: [112, 115]) { s.removeFirst() }                      // ps
        for i in s.indices.dropLast() where s[i + 1] == 101 || s[i + 1] == 105 || s[i + 1] == 121 {   // before e, i, y
            if s[i] == 99 { s[i] = 115 } else if s[i] == 103 { s[i] = 74 }     // c as s, g as J
        }
        var out: [UInt8] = []
        out.reserveCapacity(s.count + 2)
        for x in s {
            switch x {
            case 99, 113: out.append(107)          // c, q: k
            case 120: out += [107, 115]            // x: ks
            case 122: out.append(115)              // z: s
            case 106: out.append(74)               // j: J
            case 121: out.append(105)              // y: i
            case 104: break                        // h
            default: out.append(x)
            }
        }
        if out.count >= 2, out.last == 101, !isVowel(out[out.count - 2]) { out.removeLast() }   // silent e
        // Doubled letters once, and of several vowels the first.
        return out.enumerated().filter { i, x in i == 0 || (x != out[i - 1] && !(isVowel(x) && isVowel(out[i - 1]))) }.map(\.element)
    }
}
