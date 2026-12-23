import Foundation

/// Part of "Clean up what I say": when someone corrects themselves ("in the shed, scratch that, in the
/// basement"), finds how far back the correction reaches and keeps only the correction.
///
/// Every place the correction could reach back to gets a score from a short list of signs (the same
/// word again, the same kind of word, how far back it is), and so does "nothing was corrected". The
/// weights were learned from about 50,000 examples; see bench/corrections. It takes well under a
/// millisecond and only ever takes words away.
enum SpokenCorrections {
    /// How sure it has to be before words go.
    static let certainty = 0.6

    static func settle(_ text: String) -> String {
        var text = text, done = 0
        for _ in 0..<6 {
            let words = text.split(separator: " ").map(String.init)
            guard let cue = cues(in: text, words).first(where: { $0.start >= done }) else { break }
            let (reach, certain, enough) = sure(words, cue)
            if certain >= enough {
                text = join(words, upTo: reach, from: cue.end).joined(separator: " ")
                done = reach
            } else {
                done = cue.end
            }
        }
        return text
    }

    /// How far back the correction most likely reaches, how certain that is, and how certain it has to be.
    static func sure(_ words: [String], _ cue: Cue) -> (reach: Int, certain: Double, enough: Double) {
        let end = sentenceEnd(words, from: cue.end)
        let options = reaches(words, before: cue.start), around = Around(words, cue, end)
        let none = score(nothing(words, cue, end))
        let scores = options.map { score(signs(words, cue, around, from: $0)) }
        let best = scores.indices.max { scores[$0] < scores[$1] }!
        let top = max(none, scores[best])
        let total = exp(none - top) + scores.reduce(0) { $0 + exp($1 - top) }
        // A whole sentence that shares no word with what follows needs a clearer case.
        let reach = options[best]
        let sweeping = (reach == 0 || ends(words[reach - 1], in: ".?!")) && !around.b[reach...].contains(around.r[0])
        // "we should wait, I mean, the data isn't ready": what is left has to fit together.
        if reach > 0, modals.contains(around.b[reach - 1]), ["det", "pron", "num", "day", "prep"].contains(around.rk[0]) { return (reach, 0, 1) }
        // "Hide them by default. Actually no, don't use a default": this adds to the sentence before.
        if sweeping, ["don't", "not", "never", "but", "because", "and"].contains(around.r[0]) { return (reach, 0, 1) }
        // "this week, actually next week": two of these never stand together, so the first goes too.
        let pointing = set("this next last the a an my your our his her their every each")
        let wider = reach > 0 && pointing.contains(around.b[reach - 1]) && pointing.contains(around.r[0]) && options.contains(reach - 1)
        return (wider ? reach - 1 : reach, exp(scores[best] - top) / total, sweeping ? 0.85 : certainty)
    }

    private static let modals = set("should can could will would must might may shall can't couldn't won't wouldn't shouldn't don't doesn't didn't let's")

    // MARK: Cues

    struct Cue { let start: Int, end: Int, name: String }

    private static let kinds: [(String, String)] = [
        ("rephrase", #"(?:(?:actually|sorry|wait|no),?\s+)?let me (?:rephrase|say|try|start|correct|restate|redo|put)(?: (?:that|this|it|again|over|myself|differently|another way|better|a different way|once more))*"#),
        ("scratch", #"(?:(?:actually|no|wait|sorry),?\s+)?(?:scratch|strike) that(?! (?:first|second|third|last|next|one|whole|entire|extra|old|clause|line|section|sentence|paragraph|item|part|word|name|out|itch)\b)"#),
        ("nowait", #"no,?\s+(?:no,?\s+)?(?:wait|weight)|(?:oh,?\s+)?(?:wait|weight),?\s+no|oh,?\s+wait|hold on|no,?\s+sorry|sorry,?\s+no|my mistake|correction|oops"#),
        ("actuallyno", #"actually,?\s+no|no,?\s+actually"#), ("rather", #"or,?\s+rather"#), ("meant", #"i meant(?: to say)?"#), ("mean", "i mean"),
        ("makethat", #"(?:(?:no|actually|sorry|wait),?\s+)?make (?:that|it)"#), ("wait", "wait|weight"), ("sorry", "sorry|excuse me"), ("actually", "actually"), ("no", "no"), ("orbare", "rather|well"),
    ]
    private static let pattern = #"(?<![\w'])(?:(?:oh|uh|um|er|ah),?\s+)?(?:"# + kinds.map { "(?<" + $0.0 + ">" + $0.1 + ")" }.joined(separator: "|") + #")(?![\w'])"#
    private static let literal: Set<String> = ["what", "which", "who", "whom", "how", "did", "do", "does", "don't", "didn't", "doesn't", "not", "that's", "if", "know", "because", "when", "things", "to"]

    /// Places where a correction may start, with words before and after them.
    static func cues(in text: String, _ words: [String]) -> [Cue] {
        let ns = text as NSString
        let matches = Rewrite.regex(pattern).matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        var spans: [(Int, Int)] = [], at = 0
        for word in words {
            let range = ns.range(of: word, options: .literal, range: NSRange(location: at, length: ns.length - at))
            spans.append((range.location, range.upperBound)); at = range.upperBound
        }
        return matches.compactMap { match in
            guard let start = spans.firstIndex(where: { $0.0 == match.range.location }), start > 0,
                  let last = spans.firstIndex(where: { $0.1 >= match.range.upperBound }), last + 1 < words.count,
                  let name = kinds.first(where: { match.range(withName: $0.0).location != NSNotFound })?.0 else { return nil }
            let before = bare(words[start - 1]), paused = ",.?!-".contains(words[start - 1].last!)
            let small = auxiliaries.contains(before) || determiners.contains(before)
            // "you know what I mean", "don't scratch that", "no, no, no": the words are meant.
            if ["mean", "meant"].contains(name), literal.contains(before) { return nil }
            if !paused, ["scratch", "rephrase", "makethat", "nowait"].contains(name), small || pronouns.contains(before) || prepositions.contains(before)
                || ["to", "please", "not", "never", "just", "and", "then", "let", "there's"].contains(before) { return nil }
            if !paused, ["no", "wait", "sorry", "orbare"].contains(name), small || prepositions.contains(before)
                || ["to", "please", "not", "very", "so", "really", "there", "say", "said", "says", "and", "or"].contains(before) { return nil }
            // "error correction,", "Equal Weight": only after a pause.
            let said = bare(words[last])
            if !paused, ["correction", "weight", "oops", "on"].contains(said) || ["wait", "actually"].contains(name) { return nil }
            if ["no", "nope"].contains(bare(words[last + 1])) { return nil }
            // "We need 20 chairs. Make it 2 rows of 10."
            if name == "makethat", ".?!".contains(words[start - 1].last!), bare(words[start]) == "make" { return nil }
            // "let me try with this approach" goes on; "let me rephrase", "let me say that again" does not.
            if name == "rephrase", !["rephrase", "that", "this", "it", "again", "over", "differently", "better", "way", "more", "myself"].contains(said), !",.:?!".contains(words[last].last!) { return nil }
            if ["no", "nowait", "wait"].contains(name), words[..<start].allSatisfy({ ["no", "oh", "yes", "yeah", "nope", "wait"].contains(bare($0)) }) { return nil }
            return Cue(start: start, end: last + 1, name: name)
        }
    }

    // MARK: Words

    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static let determiners = set("the a an my your our his her their this that these those some any no every each")
    private static let prepositions = set("in on at to for from with by of about into over under after before between during until till since around near through against without within behind across towards toward per via")
    private static let pronouns = set("i you he she it we they me him us them who that there i'm you're he's she's it's we're they're i've you've we've they've i'll you'll he'll she'll we'll they'll i'd you'd we'd they'd that's there's what's let's")
    private static let auxiliaries = set("is are was were be been am do does did have has had can could will would should may might must shall isn't aren't wasn't weren't don't doesn't didn't haven't hasn't hadn't can't couldn't won't wouldn't shouldn't")
    private static let conjunctions = set("and or but so because if when while that which though although unless as than then")
    private static let questions = set("what who where why how when which whose")
    private static let days = set("monday tuesday wednesday thursday friday saturday sunday today tomorrow tonight yesterday january february march april may june july august september october november december")
    private static let numbers = set("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million half quarter first second third fourth fifth")
    private static let common = set("the a an my your our his her their this that i i'm i'll you he she it it's we we're they in on at to for from with by of about is are was were do does did can could will would should have has had not no yes and or but so because if when what who where why how let's let just maybe please send make get go come take put tell ask call use try add need want think know there there's then more less like all one two")

    private static func bare(_ word: String) -> String {
        func letter(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        let w = word.lowercased().replacingOccurrences(of: "’", with: "'")
        let head = w.drop { !letter($0) && !"$€£#@/~.".contains($0) }
        return String(head.reversed().drop { !letter($0) && !"%+#".contains($0) }.reversed())
    }

    private static func kind(_ word: String, capitalCounts: Bool) -> String {
        let b = bare(word)
        if b.isEmpty { return "x" }
        if days.contains(b) { return "day" }
        if b.contains(where: \.isNumber) || numbers.contains(b) { return "num" }
        for (words, name) in [(determiners, "det"), (prepositions, "prep"), (pronouns, "pron"), (auxiliaries, "aux"), (conjunctions, "conj"), (questions, "wh")] where words.contains(b) { return name }
        if capitalCounts, word.drop(while: { "\"'(".contains($0) }).first?.isUppercase == true { return "name" }
        for ending in ["ing", "ed", "ly", "s"] where b.hasSuffix(ending) { return ending }
        return "word"
    }

    private static func ends(_ word: String, in marks: String) -> Bool { word.last.map { marks.contains($0) } ?? false }

    /// How alike two words are spelled, from 0 to 1.
    private static func likeness(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let x = Array(a), y = Array(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var next = [i]
            for k in 1...y.count { next.append(min(row[k] + 1, next[k - 1] + 1, row[k - 1] + (x[i - 1] == y[k - 1] ? 0 : 1))) }
            row = next
        }
        return 1 - Double(row[y.count]) / Double(max(x.count, y.count))
    }

    /// Words the two share in the same order.
    private static func shared(_ a: ArraySlice<String>, _ b: ArraySlice<String>) -> Int {
        let y = Array(b)
        var row = [Int](repeating: 0, count: y.count + 1)
        for word in a {
            var next = [0]
            for k in 0..<y.count { next.append(word == y[k] && !word.isEmpty ? row[k] + 1 : max(row[k + 1], next[k])) }
            row = next
        }
        return row[y.count]
    }

    private static func sentenceEnd(_ words: [String], from start: Int) -> Int {
        for k in start..<words.count where ends(words[k], in: ".?!") && !Rewrite.matches(#"^[A-Za-z]\.|.*\b[ap]\.m\.$"#, words[k]) { return k + 1 }
        return words.count
    }

    /// How far back it may reach: at most 30 words, at most into the sentence before.
    private static func reaches(_ words: [String], before start: Int) -> [Int] {
        var stops = 0, out: [Int] = []
        for j in stride(from: start - 1, to: max(-1, start - 31), by: -1) {
            out.append(j)
            if j > 0, ends(words[j - 1], in: ".?!") { stops += 1; if stops >= 2 { break } }
        }
        return out
    }

    private static func join(_ words: [String], upTo j: Int, from end: Int) -> [String] {
        var rest = Array(words[end...])
        if j == 0 || ends(words[j - 1], in: ".?!") {
            rest[0] = rest[0].prefix(1).uppercased() + rest[0].dropFirst()
        } else if rest[0].first?.isUppercase == true, ends(words[end - 1], in: ".:?!"), !["name", "word", "day", "s", "ed", "ing", "ly", "num", "x"].contains(kind(rest[0], capitalCounts: false)),
                  bare(rest[0]) != "i", !bare(rest[0]).hasPrefix("i'") {
            rest[0] = rest[0].prefix(1).lowercased() + rest[0].dropFirst()
        }
        return Array(words[..<j]) + rest
    }

    // MARK: Signs

    private typealias Signs = [String: Double]
    private static func score(_ signs: Signs) -> Double { signs.reduce(0) { $0 + (weights[$1.key] ?? 0) * $1.value } }

    private static let weak: Set<String> = ["no", "sorry", "actually", "mean", "wait", "orbare"]
    private static let combined = ["first_same", "two_same", "three_same", "kind_same", "first_near", "start", "aftercomma", "n1", "n2", "n3", "n4_6", "n7_12", "n13", "overlap_none", "closer_match", "num_num", "name_name", "day_day",
                                   "end_comma", "end_stop", "end_none", "after_comma", "after_stop", "after_none", "R_clause", "R_clause_start", "R_clause_notstart", "last_same", "last_kind_same", "inner_stop"]

    /// The words on both sides of a cue: as written, without marks, and what kind of word each is.
    private struct Around {
        let left: [String], right: [String], b: [String], r: [String], lk: [String], rk: [String], plain: [String], first: String

        init(_ words: [String], _ cue: Cue, _ end: Int) {
            left = Array(words[..<cue.start]); right = Array(words[cue.end..<end])
            b = left.map(bare); r = right.map(bare)
            lk = words[..<cue.start].indices.map { kind(words[$0], capitalCounts: $0 > 0 && !ends(words[$0 - 1], in: ".?!")) }
            let midSentence = !["rephrase", "scratch"].contains(cue.name) && !ends(words[cue.end - 1], in: ".?!")
            rk = right.prefix(12).enumerated().map { kind($1, capitalCounts: $0 > 0 || midSentence) }
            plain = left.map { kind($0, capitalCounts: false) }
            first = kind(words[cue.end], capitalCounts: false)
        }
    }

    /// What speaks for the correction replacing words `j` up to the cue.
    private static func signs(_ words: [String], _ cue: Cue, _ around: Around, from j: Int) -> Signs {
        let c0 = cue.start, c1 = cue.end, n = c0 - j, name = cue.name
        let left = around.left, right = around.right, b = around.b, r = around.r, lk = around.lk, rk = around.rk
        var f: Signs = [:]
        f.reserveCapacity(120)
        func on(_ key: @autoclosure () -> String, _ yes: Bool) { if yes { f[key()] = 1 } }
        f["cue_" + name] = 1
        let comma = ends(left[c0 - 1], in: ",-"), stop = ends(left[c0 - 1], in: ".?!")
        on("end_comma", comma); on("end_stop", stop); on("end_none", !comma && !stop)
        let afterComma = ends(words[c1 - 1], in: ","), afterStop = ends(words[c1 - 1], in: ".:?!")
        on("after_comma", afterComma); on("after_stop", afterStop); on("after_none", !afterComma && !afterStop)
        on("n1", n == 1); on("n2", n == 2); on("n3", n == 3); on("n4_6", (4...6).contains(n)); on("n7_12", (7...12).contains(n)); on("n13", n > 12); f["logn"] = log(Double(n))
        let start = j == 0 || ends(words[j - 1], in: ".?!")
        on("start", start); on("aftercomma", !start && ends(words[j - 1], in: ","))
        f["inner_stop"] = Double(left[j..<(c0 - 1)].filter { ends($0, in: ".?!") }.count); f["inner_comma"] = Double(left[j..<(c0 - 1)].filter { ends($0, in: ",") }.count)
        let same = b[j] == r[0] && !b[j].isEmpty
        on("first_same", same); on("first_same_long", same && ["word", "name", "s", "ed", "ing", "num"].contains(lk[j]))
        on("two_same", r.count > 1 && n > 1 && b[j...].prefix(2) == r[...].prefix(2)); on("three_same", r.count > 2 && n > 2 && b[j...].prefix(3) == r[...].prefix(3))
        on("first_near", likeness(b[j], r[0]) >= 0.5 && !same)
        on("last_same", n > 1 && !b[c0 - 1].isEmpty && r[min(r.count, max(0, n - 3))..<min(r.count, n + 3)].contains(b[c0 - 1]))
        let sameKind = lk[j] == rk[0]
        on("kind_same", sameKind); on("kind_" + lk[j] + "_same", sameKind); on("kinds2", n > 1 && rk.count > 1 && lk[j...].prefix(2) == rk[...].prefix(2))
        f["R_" + rk[0]] = 1; f["Lj_" + lk[j]] = 1
        if j > 0 { f["prev_" + lk[j - 1]] = 1; on("prev_eq_r0", b[j - 1] == r[0]) }
        let m = shared(b[j...], r[...].prefix(n + 4))
        let overlap = Double(m) / Double(n)
        f["overlap"] = overlap; f["overlap_cnt"] = Double(min(m, 6)) / 6; on("overlap_none", m == 0)
        on("later_match", r.count > 1 && (0..<j).contains { b[$0] == r[0] && $0 + 1 < b.count && b[$0 + 1] == r[1] })
        on("closer_match", ((j + 1)..<max(j + 1, c0)).contains { b[$0] == r[0] })
        on("Rlen_short", right.count <= 3); on("Rlen_long", right.count >= 9); f["n_vs_R"] = min(1, Double(n) / Double(right.count)); on("n_gt_R", n > right.count)
        let clause = ["pron", "wh"].contains(rk[0]) || (rk.count > 1 && rk.prefix(4).contains("aux"))
        on("R_clause", clause); on("R_clause_start", clause && start); on("R_clause_notstart", clause && !start)
        on("last_kind_same", lk[c0 - 1] == rk[min(n, rk.count) - 1])
        for (key, type) in [("num_num", "num"), ("name_name", "name"), ("day_day", "day")] { on(key, lk[c0 - 1] == type && rk[0] == type) }
        if weak.contains(name) {
            f["weak_overlap"] = overlap; on("weak_same", same); on("weak_commas", comma && afterComma); on("weak_kind", sameKind); on("weak_nocomma", !comma && !stop)
        }
        if ["scratch", "rephrase"].contains(name) { on("strong_start", start); on("strong_same", same); f["strong_overlap"] = overlap }

        // How the cue combines with the main signs, and the words themselves.
        for key in combined { if let v = f[key], v != 0 { f[name + "*" + key] = v } }
        f[name + "*overlap"] = overlap
        f["r0=" + (common.contains(r[0]) ? r[0] : "?")] = 1; f["w=" + (common.contains(b[j]) ? b[j] : "?")] = 1
        if j > 0 { f["p=" + (common.contains(b[j - 1]) ? b[j - 1] : "?")] = 1 }
        on("kind*start", sameKind && start); on("same*start", same && start)
        let short = right.count <= 4
        on("short*start", short && start); on("short*far", short && n > 4); on("short*n1", short && n == 1); on("short*kind", short && sameKind); on("short*first", short && same); on("short*" + name + "*start", short && start)
        let typed = f["num_num"] != nil || f["name_name"] != nil || f["day_day"] != nil
        on("typed*n1", typed && n == 1); on("typed*far", typed && n > 4); on("typed*" + name + "*n1", typed && n == 1)
        // The same unit follows both numbers: "12 chairs, no, 15 chairs".
        on("unit", n == 2 && c1 + 1 < words.count && !b[c0 - 1].isEmpty && b[c0 - 1] == bare(words[c1 + 1]))
        let prep = sameKind && lk[j] == "prep", det = sameKind && lk[j] == "det"
        on("both_prep", prep); on("both_det", det); on("both_prep_near", prep && n <= 4); on("both_det_near", det && n <= 5)
        let nearer = around.plain[(j + 1)...].contains(around.first)
        on("nearer_kind", nearer); on("nearer_kind*" + name, nearer)
        f["len_diff"] = Double(min(8, abs(n - right.count))) / 8; on("len_same", n == right.count)
        return f
    }

    /// What speaks for nothing having been corrected.
    private static func nothing(_ words: [String], _ cue: Cue, _ end: Int) -> Signs {
        let c0 = cue.start, c1 = cue.end, name = cue.name, count = end - c1
        var f: Signs = ["N": 1, "N_" + name: 1]
        func on(_ key: String, _ yes: Bool) { if yes { f[key] = 1 } }
        let last = words[c0 - 1]
        let comma = ends(last, in: ",-"), stop = ends(last, in: ".?!"), afterComma = ends(words[c1 - 1], in: ","), afterStop = ends(words[c1 - 1], in: ".:?!")
        on("N_comma", comma); on("N_stop", stop); on("N_none", !comma && !stop); on("N_after_comma", afterComma); on("N_after_none", !afterComma && !afterStop)
        on("N_" + name + "_nocomma", !comma && !stop); on("N_" + name + "_after", !afterComma && !afterStop); on("N_question", ends(last, in: "?")); on("N_Rlong", count >= 9)
        let k = kind(words[c1], capitalCounts: false)
        f["N_R_" + k] = 1; f["N_" + name + "_R_" + k] = 1; f["N_L_" + kind(last, capitalCounts: true)] = 1
        let r0 = bare(words[c1]), l = bare(last), shown = common.contains(r0) ? r0 : "?"
        f["Nr0=" + shown] = 1; f["Nl=" + (common.contains(l) ? l : "?")] = 1; f["N_" + name + "_r0=" + shown] = 1
        f["N_" + name + "_" + (comma ? "c" : stop ? "s" : "n") + (afterComma ? "c" : afterStop ? "s" : "n")] = 1
        on("N_" + name + "_short", count <= 3); on("N_" + name + "_last", end == words.count); on("N_" + name + "_first", c0 <= 2)
        let echo = words[max(0, c0 - 8)..<c0].contains { bare($0) == r0 }
        on("N_echo", echo); on("N_" + name + "_echo", echo)
        return f
    }

    private static let weights: [String: Double] = {
        var out: [String: Double] = [:]
        for line in learned.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            if parts.count == 2, let value = Double(parts[1]) { out[String(parts[0])] = value }
        }
        return out
    }()
}
