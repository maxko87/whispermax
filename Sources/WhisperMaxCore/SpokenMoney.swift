import Foundation

/// Part of "Clean up what I say": thousands said with a K, written the way people type money.
/// "twenty or thirty K" -> "$20-30k", "one fifty K" -> "$150k". Only when the dictation is about money:
/// "a five K run" and "4K video" stay as they are.
enum SpokenMoney {
    private static let small = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                                "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                                "seventeen": 17, "eighteen": 18, "nineteen": 19]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
    private static let digit = "one|two|three|four|five|six|seven|eight|nine"
    private static let teen = "ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen"
    private static let ten = "twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety"
    /// One amount, 1 to 999: digits, or words such as "a hundred and fifty", "one fifty five", "thirty".
    private static let amount: String = {
        let tens = "(?:" + ten + ")(?:[ -](?:" + digit + "))?"
        let below100 = "(?:" + tens + "|" + teen + "|" + digit + ")"
        return #"(\d{1,3}(?:\.\d)?|(?:a|"# + digit + #")[ -]hundred(?:[ -]and)?(?:[ -]"# + below100 + #")?|(?:"# + digit + #")[ -]"# + tens + "|" + below100 + ")"
    }()
    private static let money = #"\$|\b(?:income|salar(?:y|ies)|pay|paid|pays|paying|payment|cost|costs|price[sd]?|budget|rent|revenue|raise[sd]?|raising|owe[sd]?|spend|spent|spending|save[sd]?|savings|offset|tax|taxes|deduct\w*|write[- ]off|bonus|invest\w*|worth|fund\w*|earn\w*|makes?|made|bucks|dollars|grand|charg\w+|fees?|valuation|arr|mrr|loan|mortgage|deposit|cash|money|profit|loss|losses|expens\w+|bill(?:s|ed)?|invoic\w+|refund\w*|comp|compensation|equity|offer|wire|donat\w+|afford|over by|under by|ask(?:ing)?|sell|sold|buy|bought|per year|a year|a month)\b"#
    private static let notMoney = #"\b(?:ran|run|runs|running|race|races|marathon|jog\w*|walk\w*|km|kilometers?|kilometres?|miles?|bike|ride|swim|steps|monitor|monitors|video|videos|tv|screen|display|resolution|footage|camera|stream\w*|ultra hd|hdr)\b"#

    /// "10K users" counts things, not dollars, even in a dictation about money.
    private static let counted = "users|followers|subscribers|views|downloads|installs|stars|people|customers|members|signups|sign-ups|visits|visitors|words|lines|rows|records|tokens|emails|requests|impressions|likes|items|units|steps|calories|miles|employees|students|copies|tickets|messages|calls|orders|accounts|devices|files|pages|clicks|leads|votes|seats|points"

    static func write(_ text: String) -> String {
        guard Rewrite.matches(#"[\d a-z]\s?k\b"#, text), Rewrite.matches(money, text), !Rewrite.matches(notMoney, text) else { return text }
        let join = #"(\s*(?:-|–|to|or|,)\s*|\s+(?:and)\s+)"#
        return Rewrite.sub(#"(\$)?\b"# + amount + #"(?:"# + join + #"\$?"# + amount + #")?\s?k\b(?![-'’]\w)(?!\s+(?:"# + counted + #")\b)"#, text) { g in
            // "$3K" is already written; leave it.
            if !g[1].isEmpty, g[4].isEmpty, g[2].first?.isNumber == true { return g[0] }
            guard let first = value(g[2]) else { return g[0] }
            guard !g[4].isEmpty else { return "$\(first)k" }
            guard let second = value(g[4]) else { return g[0] }
            return g[3].lowercased().contains("and") ? "$\(first)k and $\(second)k" : "$\(first)-\(second)k"
        }
    }

    /// The amount in thousands, written with digits; nil when the words are not one number.
    static func value(_ said: String) -> String? {
        if said.first?.isNumber == true { return said }
        var words = said.lowercased().split { $0 == " " || $0 == "-" }.map(String.init).filter { $0 != "and" }
        if words.first == "a" {
            guard words.count > 1, words[1] == "hundred" else { return nil }
            words[0] = "one"
        }
        if let h = words.firstIndex(of: "hundred") {
            guard h == 1, let left = small[words[0]], left < 10, let right = h + 1 < words.count ? below100(Array(words[(h + 1)...])) : 0 else { return nil }
            return String(left * 100 + right)
        }
        // "one fifty", "two fifty five": hundreds said the short way.
        if words.count >= 2, let left = small[words[0]], left < 10, tens[words[1]] != nil, let right = below100(Array(words.dropFirst())) {
            return String(left * 100 + right)
        }
        return below100(words).map(String.init)
    }

    private static func below100(_ words: [String]) -> Int? {
        if words.count == 1 { return small[words[0]] ?? tens[words[0]] }
        if words.count == 2, let ten = tens[words[0]], let unit = small[words[1]], unit < 10 { return ten + unit }
        return nil
    }
}
