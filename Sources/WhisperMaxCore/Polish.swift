import Foundation

/// "Smarter clean-up": after the rules, a language model on this Mac reads the text once more and fixes
/// what rules cannot, such as misheard words that only the context gives away. This file holds the
/// parts that need no model: what it is asked, and the checks its answer must pass before it is used.
public enum Polish {
    /// What the model is told, followed by the text. Tested on Voice Arena's recordings and on written
    /// dictations it had never seen (see bench/README.md).
    public static let instructions = """
    You clean up text from a dictation app. The text is what speech recognition heard, after basic clean-up.
    Fix only what is clearly wrong:
    - words the recognizer misheard, when the context makes the intended word obvious (names, technical terms, homophones)
    - filler words and false starts the speaker did not mean to keep
    - when the speaker corrects themselves ("X, no, Y" or "X, sorry, Y"), keep only the correction
    - numbers, times, money, phone numbers, emails and code written the way a person would type them
    Do not rephrase, reorder, summarize or add anything. If nothing is clearly wrong, return the text exactly as it is.
    Reply with the cleaned text only.

    Text:
    """

    /// The whole prompt in the model's chat format, with its thinking step turned off.
    public static func prompt(_ text: String) -> String {
        promptLead + " " + text + "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
    }

    /// The part of every prompt before the text. The model reads it once and reuses that for each dictation.
    public static let promptLead = "<|im_start|>user\n" + instructions

    /// The most pieces the model may write: a clean-up is never much longer than what it cleans.
    public static func pieceLimit(forTextPieces count: Int) -> Int { count + count / 2 + 16 }

    /// Texts this short or this long are typed as the rules left them: too little to fix, or too slow.
    public static func isWorthAsking(_ text: String) -> Bool {
        let n = words(text).count
        return n >= 2 && n <= 400
    }

    /// The model's answer when it is a believable clean-up of `original`, otherwise `original`. The model
    /// is told to change little; an answer that adds, drops or changes much more than that is a model
    /// answering the text instead of cleaning it, or getting a number wrong, so it is not used.
    public static func accept(_ answer: String, for original: String) -> String {
        var text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["Text:", "Cleaned text:", "Cleaned:"] where text.hasPrefix(lead) && !original.hasPrefix(lead) {
            text = String(text.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
        }
        if text.count >= 2, text.first == "\"", text.last == "\"", original.first != "\"" {
            text = String(text.dropFirst().dropLast())
        }
        guard !text.isEmpty, !text.contains("\n") || original.contains("\n") else { return original }
        if text == original { return original }

        let was = words(original), now = words(text)
        // Corrections take words out, so fewer is fine up to a point; more words than were said is not.
        guard now.count <= was.count + max(2, was.count / 10) else { return original }
        if was.count >= 8 { guard now.count * 10 >= was.count * 3 else { return original } }

        // Every number in the answer must have been said, in digits or in words: it may drop a number the
        // speaker took back or write "twelve fifteen" as 12:15, never make one up or change a digit.
        // A long number may be split into groups ("6195550164" as 619-555-0164), but only with every digit kept.
        let runs = numbers(original), said = spokenNumbers(original)
        let grouped = text.replacingOccurrences(of: #"(?<=\d)[-. ()]+(?=\d)"#, with: "", options: .regularExpression)
        guard numbers(text).allSatisfy({ n in
            said.contains(n) || runs.contains(n) || n.allSatisfy { $0 == "0" }
                || runs.contains { $0.contains(n) && grouped.contains($0) }
        }) else { return original }

        // Nearly every word must be one that was said, or sound like one (a misheard word put right).
        let heard = Set(was)
        let pairs = Set(zip(was, was.dropFirst()).map { $0 + $1 })
        let kept = now.filter { w in
            // Numbers were checked above.
            w.contains { $0.isASCII && $0.isNumber } || heard.contains(w) || pairs.contains(w) || w.count <= 2
                || heard.contains { close(w, $0) } || pairs.contains { close(w, $0) }
        }
        guard kept.count * 10 >= now.count * 8 else { return original }
        return text
    }

    /// Lowercased words without punctuation, keeping digits and the inside of emails and code.
    static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber || "'@._-/".contains($0)) }
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'._-/")) }
            .filter { !$0.isEmpty }
    }

    /// Runs of digits, ignoring the commas in "15,000".
    static func numbers(_ text: String) -> [String] {
        text.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)
            .split { !($0.isASCII && $0.isNumber) }.map(String.init)
    }

    private static let units = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                                "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                                "seventeen": 17, "eighteen": 18, "nineteen": 19, "oh": 0,
                                "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
                                "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14,
                                "fifteenth": 15, "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
                               "twentieth": 20, "thirtieth": 30, "fortieth": 40, "fiftieth": 50, "sixtieth": 60, "seventieth": 70,
                               "eightieth": 80, "ninetieth": 90]
    private static let scales = ["hundred": 100, "thousand": 1_000, "million": 1_000_000, "hundredth": 100, "thousandth": 1_000]

    /// Every way the numbers said in words could be written in digits: "twelve forty" gives 12, 40 and 1240,
    /// "sixty two thousand" gives 62000, "six one nine" gives 619.
    static func spokenNumbers(_ text: String) -> Set<String> {
        var out = Set<String>(), run: [Int] = [], scaled = 0, lastWasTens = false
        func close() {
            for i in run.indices {
                out.insert(String(run[i]))
                var joined = ""
                for j in i..<min(run.count, i + 10) { joined += String(run[j]); out.insert(joined) }
            }
            run = []; scaled = 0; lastWasTens = false
        }
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init) {
            if let unit = units[word], !(word == "oh" && run.isEmpty) {
                if lastWasTens, unit < 10, let last = run.last { run[run.count - 1] = last + unit }
                else if scaled > 0, unit < scaled, let last = run.last { run[run.count - 1] = last + unit }
                else { run.append(unit) }
                lastWasTens = false
            } else if let ten = tens[word] {
                if scaled > 0, ten < scaled, let last = run.last { run[run.count - 1] = last + ten } else { run.append(ten) }
                lastWasTens = true
            } else if let scale = scales[word] {
                if let last = run.last, last < scale { run[run.count - 1] = last * scale } else { run.append(scale) }
                scaled = scale; lastWasTens = false
            } else if word == "and", !run.isEmpty, scaled > 0 {
                continue
            } else if !run.isEmpty {
                close()
            }
        }
        close()
        return out
    }

    /// Two words that differ in at most a third of their letters, so one could be a mishearing of the other.
    static func close(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        let allowed = max(1, max(x.count, y.count) / 3)
        guard abs(x.count - y.count) <= allowed else { return false }
        var row = Array(0...y.count)
        for i in 1...max(1, x.count) where !x.isEmpty {
            var next = [i] + Array(repeating: 0, count: y.count)
            for j in 1...max(1, y.count) where !y.isEmpty {
                next[j] = min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            row = next
        }
        return row[y.count] <= allowed
    }
}
