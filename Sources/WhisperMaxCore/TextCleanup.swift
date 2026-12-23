import Foundation

public enum TextCleanup {
    /// Phrases Whisper is known to invent from silence or noise. Only dropped when the
    /// audio had very little actual speech, so a real "Thank you." still goes through.
    static let silenceHallucinations: Set<String> = [
        "you", "thank you", "thanks", "thank you very much", "thanks for watching",
        "thank you for watching", "thank you so much for watching", "bye", "bye bye",
        "please subscribe", "subtitles by the amaraorg community", "okay", "so",
        "the end", "music", "applause", "silence", "blank_audio", "inaudible",
    ]

    /// Turns raw model output into text ready to paste.
    public static func clean(_ raw: String) -> String {
        var text = raw
        // Bracketed tags like [BLANK_AUDIO], (music), *coughs*.
        text = text.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\b(music|applause|laughs?|laughter|silence|inaudible|coughs?|sighs?)\b[^)]*\)|\*[^*]+\*"#,
                                         with: " ", options: [.regularExpression, .caseInsensitive])
        text = answer(text) ?? removeFillers(text)
        // "dot dot dot" said aloud is an ellipsis. It is put in at the end, so that no rule below takes it for noise.
        if text.range(of: "dot", options: .caseInsensitive) != nil {
            text = Rewrite.sub(#"(?:^|[,.]?\s+)dot(?:[,.]?\s+dot){2,}\b(?!\s+(?:slash|com|org|net|io)\b)[,.]?"#, "\u{3}", text)
        }
        text = text.split(separator: "\n", omittingEmptySubsequences: false).map { collapseRepeats(String($0)) }.joined(separator: "\n")
        // Collapse whitespace on each line and tidy space before punctuation.
        text = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #" +([,.!?;:])(?![\w/]|\./)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"^[\s,.;:-]+"#, with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Leading "..." that Whisper adds when a clip starts mid-word.
        while text.hasPrefix("...") || text.hasPrefix("…") {
            text = String(text.drop(while: { $0 == "." || $0 == "…" })).trimmingCharacters(in: .whitespaces)
        }
        text = spelledNumbers(bareTimes(colonTimes(text)))
        return capitalizeFirst(Rewrite.sub(#"^\x{3}\s*"#, "...", text).replacingOccurrences(of: "\u{3}", with: "..."))
    }

    /// "Uh-huh", "Mm-hmm" and "Hmm" said alone are the whole message, not a filler.
    private static func answer(_ text: String) -> String? {
        Rewrite.matches(#"^\s*(?:uh[ -]?huh|mm+[ -]?h+mm*|h+m{2,}|uh[ -]?oh|uh[ -]uh)[.!?]?\s*$"#, text) ? text.trimmingCharacters(in: .whitespaces) : nil
    }

    /// Removes standalone "um", "uh", "erm" and friends, keeping sentence capitalization intact.
    static func removeFillers(_ text: String) -> String {
        let filler = #"(?:u+m+|u+h+|e+r+m+|h+m+|m+h+m+|u+h+m+)"#
        // Someone talking about the sounds themselves: "drop um and uh".
        if Rewrite.matches(#"\b"# + filler + #"\b,?\s+(?:or|and)\s+"# + filler + #"\b"#, text) { return text }
        var out = text
        // Filler at the start of a sentence: "Um, so I think" -> "So I think"
        let sentenceStart = try! NSRegularExpression(pattern: #"(^|[.!?]\s+)"# + filler + #"\b[,.]?\s*([a-z])?"#, options: [.caseInsensitive])
        out = replace(sentenceStart, in: out) { match, ns in
            let prefix = ns.substring(with: match.range(at: 1))
            let next = match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)).uppercased() : ""
            return prefix + next
        }
        // Filler mid-sentence: "I was, uh, thinking" -> "I was thinking"
        // After "yeah" or "okay" the pause was real: "Yeah, um, that works" -> "Yeah, that works"
        out = Rewrite.sub(#"\b(yeah|yes|no|okay|ok|well|sure|right|hi|hey|thanks|oh|ah),\s+"# + filler + #",\s+"#, "$1, ", out)
        let middle = try! NSRegularExpression(pattern: #",?\s+"# + filler + #"\b,?(?=\s|[.!?]|$)"#, options: [.caseInsensitive])
        out = middle.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        // "So, er, I think": only between pauses, and never the emergency room.
        out = Rewrite.sub(#",\s+(?-i:er),\s+"#, " ", out)
        return Rewrite.sub(#"(^|[.!?]\s+)(?-i:[Ee]r),\s+(\w)"#, out) { $0[1] + $0[2].uppercased() }
    }

    /// Words people double on purpose ("very very", "no no", "had had"), never collapsed.
    static let deliberateDoubles: Set<String> = [
        "had", "that", "very", "no", "so", "bye", "ha", "haha", "really", "knock", "yeah", "yes", "go", "is",
        "dot", "please", "many", "way", "far", "long", "never", "wait", "okay", "hey", "there", "now", "again", "more",
    ]

    static let spokenNumbers: Set<String> = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
        "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty",
        "seventy", "eighty", "ninety",
    ]

    /// Numbers repeat for real: "five five five", "twenty twenty two", "one two one two", "oh oh seven".
    private static func isAllNumbers(_ run: ArraySlice<String>, in words: [String]) -> Bool {
        func isNumber(_ word: String) -> Bool {
            let bare = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
            return spokenNumbers.contains(bare) || (!bare.isEmpty && bare.allSatisfy(\.isNumber))
        }
        let isOh = { (word: String) in ["oh", "o"].contains(word.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        guard run.allSatisfy({ isNumber($0) || isOh($0) }) else { return false }
        // "oh oh" on its own is a stutter; next to a number it is two zeros.
        return run.contains(where: isNumber) || (run.startIndex > 0 && isNumber(words[run.startIndex - 1]))
            || (run.endIndex < words.count && isNumber(words[run.endIndex]))
    }

    /// Doubles that are right as they stand: "log in in a private window", "turn it on on Sunday",
    /// "gave her her keys", "what we do do well", "the point he made made sense".
    private static func isGrammatical(_ word: String, at i: Int, in words: [String]) -> Bool {
        func bare(_ j: Int) -> String { words.indices.contains(j) ? words[j].lowercased().trimmingCharacters(in: .punctuationCharacters) : "" }
        let before = bare(i - 1), after = bare(i + 2)
        let earlier = (max(0, i - 5)..<i).map(bare)
        switch word {
        case "in":
            return earlier.suffix(2).contains { ["log", "logs", "logged", "logging", "sign", "signs", "signed", "signing", "check", "checks", "checked", "checking",
                                                 "come", "comes", "came", "coming", "drop", "dropped", "move", "moved", "moving", "settle", "settled", "turn", "turned", "hand", "handed", "call", "called", "phone", "phoned", "stay", "stayed", "clock", "clocked"].contains($0) }
        case "on":
            return earlier.contains { ["turn", "turns", "turned", "turning", "switch", "switched", "heat", "light", "lights", "log", "logged", "going", "go", "goes", "went", "put", "leave", "left", "move", "moved", "come", "comes", "came"].contains($0) }
        case "her":
            return ["give", "gives", "gave", "giving", "tell", "tells", "told", "show", "showed", "send", "sent", "hand", "handed", "bring", "brought", "get", "got", "offer", "offered", "owe", "owed", "teach", "taught", "read", "buy", "bought", "make", "made", "find", "found"].contains(before)
        case "him":
            return after == "and"
        case "like":
            return ["you", "i", "we", "they", "he", "she"].contains(before) && ["him", "her", "them", "me", "you"].contains(after)
        case "do":
            return earlier.suffix(2).contains("what") || earlier.suffix(3).contains("thing")
        case "made":
            return after == "sense" || after == "it" || after == "me" || after == "us"
        default: return false
        }
    }

    /// Marks people say by name, often twice in a row.
    static let symbols: Set<String> = ["slash", "backslash", "dot", "dash", "hyphen", "underscore", "equals", "asterisk", "star", "hash", "hashtag", "colon", "plus", "tilde", "quote", "backtick", "pipe", "ampersand"]

    /// Drops stutters that a verbatim model writes down: a word or a run of up to three words said
    /// twice in a row ("I I would", "would would", "I would I would"). Whisper already leaves these
    /// out; Parakeet transcribes them as spoken. Only repeats with nothing but a space between them
    /// are touched, so "Bye, bye." and "Go. Go." stay.
    public static func collapseRepeats(_ text: String) -> String {
        var words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        // A bare word is letters, digits and apostrophes only: nothing like a comma after it.
        func isBare(_ w: String) -> Bool { w.allSatisfy { $0.isLetter || $0.isNumber || $0 == "'" } }
        func trailingTrimmed(_ w: String) -> String {
            String(w.reversed().drop(while: { $0.isPunctuation }).reversed())
        }
        var i = 0
        while i < words.count {
            var collapsed = false
            // Three times or more is on purpose: "it prints retry retry retry".
            if isBare(words[i]), words[i].count > 4 {
                let word = words[i].lowercased()
                let run = words[i...].prefix { trailingTrimmed($0).lowercased() == word }.count
                if run >= 3 { i += run; continue }
            }
            for n in stride(from: 3, through: 1, by: -1) where i + 2 * n <= words.count {
                let first = Array(words[i..<(i + n)])
                var second = Array(words[(i + n)..<(i + 2 * n)])
                second[n - 1] = trailingTrimmed(second[n - 1])
                guard first.allSatisfy(isBare), second.allSatisfy(isBare),
                      first.map({ $0.lowercased() }) == second.map({ $0.lowercased() }) else { continue }
                // A path said aloud: "slash nginx slash nginx dot conf"; "dash dash verbose", "https colon slash slash".
                if first.contains(where: { symbols.contains($0.lowercased()) }) { continue }
                // Nothing but the double: "Testing testing", "Night night", "Bora Bora".
                if n == 1, words.count == 2, first[0].count > 3 { continue }
                // "Is is the demo still on?" is never on purpose; "what it is is a mess" can be.
                let opens = (i == 0 || ".?!".contains(words[i - 1].last ?? " ")) && i + 2 < words.count && !["a", "an", "not", "used"].contains(words[i + 2].lowercased())
                if n == 1, deliberateDoubles.contains(first[0].lowercased()), !(opens && first[0].lowercased() == "is") { continue }
                if isAllNumbers(words[i..<(i + 2 * n)], in: words) { continue }
                if n == 1, isGrammatical(first[0].lowercased(), at: i, in: words) { continue }
                // A name said twice is the name: "Duran Duran", "Walla Walla".
                if i > 0, n == 1, first[0] != "I", first[0].first?.isUppercase == true, words[i + 1].first?.isUppercase == true { continue }
                // Keep the second copy: it carries any punctuation that follows. It also takes over
                // a capital from the first ("The the cat" becomes "The cat").
                if first[0].first?.isUppercase == true, let c = words[i + n].first, c.isLowercase {
                    words[i + n] = c.uppercased() + words[i + n].dropFirst()
                }
                words.removeSubrange(i..<(i + n))
                collapsed = true
                break
            }
            // After a collapse, look again at the same spot ("then then then").
            if !collapsed { i += 1 }
        }
        return pausedRepeats(words).joined(separator: " ")
    }

    /// Small words said again after a pause: "the, the, the small room", "I'll be there in, in ten
    /// minutes". Only words that cannot end one thought and start the next, so "I like it, it works"
    /// and "I love you, you know" stay.
    private static func pausedRepeats(_ text: [String]) -> [String] {
        let small: Set<String> = ["the", "a", "an", "my", "your", "our", "his", "their", "to", "of", "for", "with", "from", "at", "in", "on", "by", "into", "and", "but", "or", "if", "when", "because", "i", "we", "they", "he", "she", "is"]
        var words = text, i = 0
        while i + 1 < words.count {
            let first = words[i].lowercased()
            guard first.hasSuffix(","), case let word = String(first.dropLast()), small.contains(word),
                  words[i + 1].lowercased().trimmingCharacters(in: [","]) == word, i + 2 < words.count else { i += 1; continue }
            let before = i > 0 ? words[i - 1].lowercased() : "", after = words[i + 2].lowercased().trimmingCharacters(in: .punctuationCharacters)
            let earlier = words[max(0, i - 6)..<i].map { $0.lowercased() }
            let real = switch word {
            case "is": ["it", "that", "this", "what", "he", "she", "there", "who", "where", "one"].contains(before) || earlier.contains("what")
                || ["it", "he", "she", "this", "that", "there", "the", "a", "my", "your", "our", "anyone", "everyone"].contains(after)
            case "at": ["least", "most", "all", "first", "last"].contains(after)
            case "for": after == "example" || after == "instance"
            case "in", "on": isGrammatical(word, at: i, in: words) || ["fact", "particular", "general", "addition", "short", "top"].contains(after)
            default: false
            }
            if real { i += 1; continue }
            if words[i].first?.isUppercase == true, let c = words[i + 1].first { words[i + 1] = c.uppercased() + words[i + 1].dropFirst() }
            words.remove(at: i)
        }
        return words
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with transform: (NSTextCheckingResult, NSString) -> String) -> String {
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += transform(match, ns)
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// Where a time is written 10.30 as often as 10:30.
    static let dottedTimes = ["GB", "IE", "ZA", "IN", "AU", "NZ", "FI", "DK", "IT", "ID"].contains(Locale.current.region?.identifier ?? "")

    /// With a British accent the speech model writes "10.30 a.m." and "at 6.45".
    static func colonTimes(_ text: String, british: Bool = dottedTimes) -> String {
        guard !british, text.contains(where: \.isNumber) else { return text }
        let time = #"\b(1[0-2]|[1-9])\.([0-5]\d)"#
        var out = Rewrite.sub(time + #"(?=\s?[ap]\.?m\b)"#, "$1:$2", text)
        // "at 10.30 tomorrow", "until 6.45.", but "at 7.25 percent", "at 3.14 meters", "from 2.10 to 2.12".
        let after = #"(?=\s+(?:tomorrow|tonight|today|sharp|on (?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:mon|tues|wednes|thurs|fri|satur|sun)day|in the (?:morning|afternoon|evening)|at night|for (?:breakfast|lunch|dinner|coffee|drinks))\b)"#
        out = Rewrite.sub(time + after, "$1:$2", out)
        let clock = #"\b(leaves?|arrives?|starts?|begins?|ends?|opens?|closes?|meet(?:ing)?|dinner|lunch|breakfast|class|train|bus|flight|call|alarm|pick (?:me|you|him|her|us|them) up|standup|stand up|appointment|wake (?:me|him|her|us|them))\b"#
        out = Rewrite.sub(#"("# + clock + #"[^.!?;:]{0,40}?\b(?:at|by|to|until|till|for|from|before|after|around)\s+)"# + time + #"(?=\s*(?:[,!?]|\.(?!\d)|$|(?:and|so|or|but|because|please)\b))"#, "$1$3:$4", out)
        return out
    }

    /// "Be there at 630" is a time. Only where a time is expected and nothing follows that would make
    /// it an address, an amount or a temperature.
    static func bareTimes(_ text: String) -> String {
        guard text.contains(where: \.isNumber) else { return text }
        let clock = #"\b(leav(?:e|es|ing)|arriv(?:e|es|ing)|lands?|starts?|starting|begins?|ends?|opens?|closes?|meet(?:ing)?|dinner|lunch|breakfast|drinks|class|practice|train|bus|flight|call|alarm|party|game|reservation|pick(?:ing)? (?:me|you|him|her|us|them) up|standup|appointment|wake (?:me|him|her|us|them) up|(?:be|get|am|is|are|i'm|we're|he's|she's|they're) (?:there|here|home|back|ready|over)|see you|come (?:over|by|home)|drop(?:ping)? by)\b"#
        let after = #"(?=\s*(?:[,!?]|\.(?!\d)|$)|\s+(?:tomorrow|tonight|today|sharp|and|so|or|but|because|please|if|in the (?:morning|afternoon|evening)|(?:on )?(?:mon|tues|wednes|thurs|fri|satur|sun)day)\b)"#
        return Rewrite.sub(clock + #"([^.!?;:$\d]{0,40}?\s(?:at|by|until|till|before|after|around)\s+)(1[0-2]|[1-9])([1-5][05]|05)"# + after, "$1$2$3:$4", text)
    }

    /// "Section 1-0-4", said one digit at a time, is section 104.
    static func spelledNumbers(_ text: String) -> String {
        guard text.contains("-") else { return text }
        let label = #"\b(section|room|unit|number|code|suite|apartment|apt|flight|gate|extension|building|highway|route|order|ticket|locker|case|pin|zip|dial|invoice|seat|row|table|bus|bay|floor|page|chapter|channel)(\s+(?:is\s+|number\s+)?)"#
        return Rewrite.sub(label + #"(\d(?:-\d){2,9})(?![\w-])"#, text) {
            let d = Array($0[3].replacingOccurrences(of: "-", with: ""))
            // Seven or ten digits are a phone number.
            let groups = d.count == 7 ? [d[..<3], d[3...]] : d.count == 10 ? [d[..<3], d[3..<6], d[6...]] : [d[...]]
            return $0[1] + $0[2] + groups.map { String($0) }.joined(separator: "-")
        }
    }

    static func capitalizeFirst(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        // Leave things like "iPhone" or "eBay" alone.
        let firstWord = text.prefix(while: { !$0.isWhitespace })
        if firstWord.dropFirst().contains(where: { $0.isUppercase }) { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// True when the transcript is a stock phrase Whisper tends to produce from near silence.
    public static func isLikelyHallucination(_ text: String, speechSeconds: Double) -> Bool {
        // A number on its own is something people say ("2025", "12:30"), and so is "dot dot dot".
        if text.contains(where: \.isNumber) || text == "..." { return false }
        let key = text.lowercased().filter { $0.isLetter || $0.isWhitespace || $0 == "_" }
            .trimmingCharacters(in: .whitespaces)
        if key.isEmpty { return true }
        return speechSeconds < 0.6 && silenceHallucinations.contains(key)
    }

    /// Joins chunk transcripts, avoiding double spaces.
    /// When audio was split mid-sentence, Whisper ends the first piece with a period and starts the
    /// next in lowercase ("engineers. one for mobile"); drop that period.
    public static func join(_ parts: [String]) -> String {
        var out = ""
        for part in parts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !part.isEmpty {
            if out.isEmpty { out = part; continue }
            if out.hasSuffix("."), !out.hasSuffix("..."), part.first?.isLowercase == true {
                out.removeLast()
            }
            out += " " + part
        }
        return out
    }
}
