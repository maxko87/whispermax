import Foundation

/// Words worth listening for in a dictation, taken from the text around the cursor in the app being
/// typed into: names and terms people rarely write ("Okafor", "kubectl", "useEffect", "calendar.ts").
/// The speech model is then nudged towards one of them only where the recording sounds like it.
/// Nothing is kept: the words live for one dictation.
public enum ContextTerms {
    /// At most this many, closest to the cursor first.
    public static let limit = 60

    /// `title`: the window's title. `before` and `after`: the text on each side of the cursor.
    /// `isEveryday`: whether a lower-case word is in everyday use (see `MadeUpWords.isEveryday`).
    public static func pick(title: String = "", before: String, after: String = "", isEveryday: (String) -> Bool) -> [String] {
        var seen: Set<String> = [], picked: [String] = []
        func take(_ words: [String]) {
            for word in words where picked.count < limit && seen.insert(word.lowercased()).inserted {
                picked.append(word)
            }
        }
        take(candidates(in: title, isEveryday: isEveryday))
        take(candidates(in: before, isEveryday: isEveryday).reversed())
        take(candidates(in: after, isEveryday: isEveryday))
        return picked
    }

    /// The words in `text` worth listening for, in order.
    static func candidates(in text: String, isEveryday: (String) -> Bool) -> [String] {
        guard !text.isEmpty else { return [] }
        let pattern = #"(?<![\w@/])[A-Za-z][A-Za-z0-9]*(?:['’][A-Za-z]+)?(?:[._-][A-Za-z0-9]+)*"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            // The name part of an email address ("d.ramirez@...") is not something anyone says that way.
            let end = match.range.location + match.range.length
            if end < ns.length, ns.substring(with: NSRange(location: end, length: 1)) == "@" { return nil }
            var word = ns.substring(with: match.range)
            // "Okafor's" is listened for as "Okafor", and "hasn't" as "has", which is everyday.
            if let ending = word.range(of: #"(n['’]t|['’](s|re|ve|ll|d|m))$"#, options: [.regularExpression, .caseInsensitive]) {
                word = String(word[..<ending.lowerBound])
            }
            return isWorthListeningFor(word, isEveryday: isEveryday) ? word : nil
        }
    }

    static func isWorthListeningFor(_ word: String, isEveryday: (String) -> Bool) -> Bool {
        let letters = word.filter(\.isLetter)
        guard word.count >= 4, word.count <= 40, letters.count >= 3 else { return false }
        // Shouting or a heading, not a name.
        if letters.count > 6, letters.allSatisfy(\.isUppercase) { return false }
        // Written the way only names and code are: "useEffect", "iPhone", "GPT4", "calendar.ts", "O'Brien".
        let inner = word.dropFirst()
        if inner.contains(where: { $0.isUppercase || $0.isNumber }) && word.contains(where: \.isLowercase) { return true }
        // File and site names and code: "calendar.ts", "vercel.app", "user_id".
        if word.contains(".") || word.contains("_") { return true }
        // "O'Brien", but not "e-mail" or "follow-up".
        if word.contains(where: { "'’".contains($0) }) { return word.first!.isUppercase }
        if word.contains("-") { return word.split(separator: "-").contains { $0.count >= 3 && !isEveryday($0.lowercased()) } }
        // Everything else, including "CORS" and a capital at the start of a sentence ("Restock"):
        // only words people rarely write.
        return !isEveryday(word.lowercased())
    }
}
