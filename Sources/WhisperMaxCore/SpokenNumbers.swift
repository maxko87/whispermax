import Foundation

/// Numbers the speech model sometimes leaves as words: digits said one by one, times and decimals.
/// It writes most numbers in digits itself; this only catches the ones it does not.
enum SpokenNumbers {
    private static let digits: [String: String] = ["zero": "0", "oh": "0", "o": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9"]
    private static let hours = "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve"
    private static let minutes: [String: String] = ["oh five": "05", "five": "05", "ten": "10", "fifteen": "15", "twenty": "20", "twenty five": "25", "thirty": "30", "thirty five": "35", "forty": "40", "forty five": "45", "fifty": "50", "fifty five": "55"]
    private static let hour: [String: String] = Dictionary(uniqueKeysWithValues: hours.split(separator: "|").enumerated().map { (String($1), String($0 + 1)) })

    static func write(_ text: String) -> String {
        guard Rewrite.matches(#"\b(?:zero|oh|o|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|vision|\d+ths?)\b"#, text) else { return text }
        var out = text
        // "four fifteen pm" -> "4:15 pm"
        out = Rewrite.sub(#"\b("# + hours + #")[ -](oh five|(?:twenty|thirty|forty|fifty)(?:[ -]five)?|ten|fifteen)(?=\s?[ap]\.?m\b)"#, out) {
            hour[$0[1].lowercased()]! + ":" + minutes[$0[2].lowercased().replacingOccurrences(of: "-", with: " ")]!
        }
        // "zero point zero zero five" -> "0.005"
        out = Rewrite.sub(#"\b(zero|one|two|three|four|five|six|seven|eight|nine)\s+point((?:\s+(?:zero|oh|one|two|three|four|five|six|seven|eight|nine))+)\b"#, out) {
            digits[$0[1].lowercased()]! + "." + joined($0[2])
        }
        // "double oh seven" -> "007"
        out = Rewrite.sub(#"\bdouble (?:oh|o)[ -](seven|one|two|three|four|five|six|eight|nine)\b"#, out) { "00" + digits[$0[1].lowercased()]! }
        // "312 five five five zero one four seven", "ticket eight eight three two"
        out = Rewrite.sub(#"(?<![\d.$€£,-])(?:\b(\d{1,6})\s+)?\b((?:zero|oh|o|one|two|three|four|five|six|seven|eight|nine)(?:\s+(?:zero|oh|o|one|two|three|four|five|six|seven|eight|nine)){2,9})\b(?!\s+(?:hundred|thousand|million|point|percent|times|o'clock|and a)\b)"#, out) {
            let all = $0[1] + joined($0[2])
            // Counting ("one two three") is not a number, and "one oh one" is too short to be sure.
            let steps = zip(all, all.dropFirst()).allSatisfy { Int(String($1))! - Int(String($0))! == 1 }
            if steps || all.count < 4 && $0[2].lowercased().range(of: #"\b(?:oh|o|zero)\b"#, options: .regularExpression) == nil { return $0[0] }
            return phone(all)
        }
        out = Rewrite.sub(#"\b(\d{1,2}) (2nds|3rds|4ths|8ths|16ths|32nds|64ths) (?=(?:of )?an? inch)"#, out) { $0[1] + "/" + $0[2].filter(\.isNumber) + " " }
        return Rewrite.sub(#"\b2020 vision\b"#, "20/20 vision", out)
    }

    /// Seven or ten digits are a phone number.
    static func phone(_ all: String) -> String {
        let d = Array(all)
        let groups = d.count == 7 ? [d[..<3], d[3...]] : d.count == 10 ? [d[..<3], d[3..<6], d[6...]] : [d[...]]
        return groups.map { String($0) }.joined(separator: "-")
    }

    private static func joined(_ words: String) -> String { words.lowercased().split(separator: " ").compactMap { digits[String($0)] }.joined() }
}
