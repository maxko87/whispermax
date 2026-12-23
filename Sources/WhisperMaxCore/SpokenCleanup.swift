import Foundation

/// The "Clean up what I say" setting, for English: drops spoken fillers ("like", "you know", an
/// opening "So") and settles simple self-corrections ("Tuesday, no wait, Wednesday"). It is a list
/// of rules rather than a language model: it adds no wait, and it can only take words away, so it
/// never answers or rewrites what was said. When a word could be meant, it stays.
public enum SpokenCleanup {
    /// Where "pounds" usually means money. Everywhere else it is mostly weight, yet the speech model
    /// writes "5,000 pounds of food" as "£5,000".
    static let poundIsMoney = ["GB", "IM", "JE", "GG", "GI", "FK", "SH"].contains(Locale.current.region?.identifier ?? "")

    static func spellOutPounds(_ text: String) -> String {
        guard text.contains("£") else { return text }
        return Rewrite.sub(#"£\s?(\d(?:[\d,.]*\d)?(?:\s(?:hundred|thousand|million|billion)\b)?)(?:\spounds?\b)?"#, "$1 pounds", text)
    }

    public static func clean(_ text: String) -> String {
        SpokenMarks.write(SpokenCode.queries(text)).split(separator: "\n", omittingEmptySubsequences: false).map { cleanLine(String($0)) }.joined(separator: "\n")
    }

    /// Compiles the rules, so that the first dictation does not wait for it.
    public static func prepare() { _ = clean("So send it to ops at example dot com, you know, on the desk, sorry, on the shelf, new line, git push dash dash help.") }

    private static func cleanLine(_ line: String) -> String {
        guard !line.isEmpty else { return line }
        var out = poundIsMoney ? line : spellOutPounds(line)
        out = WrittenForms.write(SpokenCorrections.settle(SpokenTakebacks.settle(settleCorrections(out))))
        // "at 6:15, sorry, 6.50": only now does the second one stand where a time does.
        out = TextCleanup.bareTimes(TextCleanup.colonTimes(out))
        out = FillerLike.drop(out)
        out = FillerLike.restore(dropBareLike(dropAsides(out)))
        out = FalseStarts.settle(out)
        out = dropOpeners(out)
        // "Dear Mrs. Okafor, so I'm writing": the opening word goes after a greeting too.
        out = Rewrite.sub(#"^((?:hi|hey|hello|dear|good (?:morning|afternoon|evening))\s+(?:(?:mr|mrs|ms|dr|miss|mister|professor)\.?\s+)?[\w'-]+(?: [A-Z][\w'-]+)?,)\s+so,?\s+(?=(?:i|i'm|i've|i'd|we|we're|we've|the|my|our|it|it's|there|there's|just)\b)"#, "$1 ", out)
        out = Rewrite.sub(#"[ \t]{2,}"#, " ", out)
        out = Rewrite.sub(#"\s+([,.!?;:])(?![\w/=]|\./)"#, "$1", out)
        // \u{4} is a full stop that belongs to a command ("git add ."), kept from the line above.
        out = out.replacingOccurrences(of: "\u{4}", with: ".").replacingOccurrences(of: "\u{5}", with: ":").trimmingCharacters(in: .whitespaces)
        // Never turn something into nothing.
        return out.contains(where: { $0.isLetter || $0.isNumber }) ? out : line
    }

    // MARK: Fillers

    /// After one of these a pause was only the filler's, so its commas go too:
    /// "and, like, nobody" becomes "and nobody", but "Friday, you know, the one" keeps a comma.
    private static let joining = "and|but|or|so|because|cause|that|if|when|then|to|of|for|with|in|on|at|the|a|an|my|your|our|is|are|was|were|be|been|it's|that's|he's|she's|we're|they're|i'm|just|really|not|can|could|should|would|will"

    private static func dropAsides(_ text: String) -> String {
        // "the rash is, you know, is better": the same word on both sides of a filler.
        var out = sub(#"\b(?!(?:had|as|if|do|that|what)\b)([\w']+),?\s+(?:you know|like|i mean),?\s+(?=\1\b)"#, "", text)
        // ", I mean, Wednesday" can be a correction, so only drop "I mean" when a clause follows.
        out = sub(#"\bjust so,? you know\b"#, "just so\u{1}you know", out)
        let restart = #"(?=(?:the|a|an|my|your|our|his|her|their|this|that|these|those|i|we|he|she|they|it|before|after|at|in|on|like|because)\b)"#
        for aside in ["like", "you know", #"i mean(?=,(?:\s+[^\s,.!?;:]+){4})"#] {
            out = sub(#"\b("# + joining + #"),\s+"# + aside + #",\s+"#, "$1 ", out)
            // What follows starts afresh ("Friday, you know, the short one"): one comma stays.
            out = sub(#",\s+"# + aside + #",\s+"# + restart, ", ", out)
            out = sub(#",\s+"# + aside + #",\s+"#, " ", out)
        }
        out = dropBareAsides(out).replacingOccurrences(of: "\u{1}", with: " ")
        // At the end: "It broke again, you know?"
        out = sub(#",\s+you know(?=[.!?]|$)"#, "", out)
        // "but like nobody", "because like it broke"
        out = sub(#"\b(but|because),?\s+like,?\s+(?=(?:i|we|he|she|it|they|you|nobody|the|this|that)\b)"#, "$1 ", out)
        // "I kind of think", "we just sort of stopped"; "a kind of", "what kind of" stay.
        out = sub(#"\b(i|we|he|she|they|just)\s+(?:kind|sort) of\s+(?!(?:a|an|the|people|person|thing|things)\b)"#, "$1 ", out)
        return out
    }

    private static let count = #"(?:almost |about |around |over |at least |maybe |nearly )?(?:[$€£]?\d|(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty|ninety|half|a (?:hundred|thousand|million|couple|few|dozen|bunch|ton|lot|minute|week|month|year|second|day))\b)"#

    /// "like" with no commas around it. It is a verb, "similar to" or "for example" at least as often
    /// as a filler, so it only goes where none of those fit.
    private static func dropBareLike(_ text: String) -> String {
        guard text.range(of: "like ", options: .caseInsensitive) != nil else { return text }
        var out = text
        // "running like ten minutes late", but "feels like ten years", "something like 40".
        out = sub(#"(?<!\b(?:look|feel|sound|seem|taste|smell|felt|act|just|more|much|less|bit|kind|stuff|look(?:s|ed)|things|thing|feels|sounds|sounded|seems|seemed|people|places|behave|treat)\s)(?<!\bsomething\s)(?<!\b(?:looking|feeling|sounding|nothing|anything|numbers|i|you|we|they|would|i'd|we'd|you'd|don't|do|really|also)\s)\blike\s+(?="# + count + ")", "", out)
        // "can you like send me", "should we like move": a verb follows, so "like" is not it.
        out = sub(#"\b((?:can|could|would|should|will|did|do|does|can't|couldn't|won't|gonna|going to|need to|have to|has to|had to|want to|wants to|trying to|try to|got to|gotta|let's|just)(?:\s+(?:i|you|we|he|she|they|it|someone|somebody))?(?:\s+just)?)\s+like\s+(?=(?:actually|just|really|literally|"# + verb + #")\b)"#, "$1 ", out)
        // "it was like totally broken", "he's like always late"
        out = sub(#"\b(is|are|was|were|be|been|it's|that's|he's|she's|we're|they're|i'm|you're|isn't|wasn't|gets?|got)\s+like\s+(?=(?:totally|completely|really|super|so|very|pretty|literally|actually|always|never|barely|basically|kind of|way|too|extremely|seriously|already|half|fully|still|not|all|halfway|stuck|here|gone|done|broken|in the middle|[a-z]{3,}ly|[a-z]{3,}ed|[a-z]+ing)\b(?!\s+(?:is|are|was)\b))"#, "$1 ", out)
        // "and like nobody told me", "so like the whole thing", ", like even just"
        out = sub(#"\b(and|but|because|so|or|then|that|if|when),?\s+like,?\s+(?=(?:i|i'm|i'll|i've|we|we're|he|he's|she|she's|it|it's|they|they're|you|nobody|everyone|everybody|there's|there|what|how|why|if|when|maybe|just|really|even|then|now|a|an|the|my|our|this|every)\b)"#, "$1 ", out)
        out = sub(#",\s+like\s+(?=(?:even|really|just|totally|literally|actually|maybe|super|seriously|i'm|i|we|he|she|they|it's|it|there's)\b)"#, ", ", out)
        // "at like step 3", "for like the whole day": nothing can be "like" after these.
        out = sub(#"\b(at|for|by|on|from|until|after|before|about)\s+like,?\s+(?!(?:that|this|minded)\b)"#, "$1 ", out)
        // "it like silently returns", "she like never calls": the verb would be "likes".
        out = sub(#"((?:^|[.,;!?]\s*|\b(?:and|but|because|so|that|when|if|until|then|where|which)\s+)(?:it|he|she|this|that|who|(?:the|my|our|his|her)\s+[a-z]+))\s+like\s+(?=(?:just|never|always|really|totally|completely|actually|[a-z]{3,}ly|[a-z]{3,}ed|[a-z]{2,}[^s\W]s|sat|went|got|came|ran|took|said|told|left|lost|broke|ate|made|had|gave|fell|kept|threw)\b)"#, "$1 ", out)
        out = sub(#"((?:^|[.,;!?]\s*|\b(?:and|but|because|so|that|when|if|until|then)\s+)(?:they|we|i))\s+like\s+(?=(?:never|totally|completely|actually|[a-z]{4,}ed|sat|went|got|came|ran|took|said|told|left|lost|broke|ate|made|had|gave|fell|kept|threw)\b)"#, "$1 ", out)
        out = sub(#"\b(i'd|we'd|i'll|we'll|they'll)\s+like\s+(?=just\b)"#, "$1 ", out)
        // "could you sort of summarize", "to kind of hold off"
        out = sub(#"\b((?:can|could|should|would|will|to|let's|must|might)(?:\s+(?:i|you|we|he|she|they))?)\s+(?:kind|sort) of\s+(?=(?:"# + verb + #")\b)"#, "$1 ", out)
        return out
    }

    private static let verb = "send|move|make|get|give|go|come|take|put|tell|ask|call|text|email|show|see|look|check|find|fix|add|remove|delete|change|update|write|read|run|start|stop|try|use|help|bring|buy|pick|drop|leave|stay|wait|meet|talk|say|explain|think|know|figure|keep|let|set|turn|put|push|pull|build|test|clean|cut|order|book|schedule|cancel|finish|do|be|have|need|sit|stand|walk|drive|eat|sleep|pay|save|share|post|sign|open|close|refactor|rewrite|split|merge|sort|grab|swing|handle|deal|remind|forward|double|circle|sync|reschedule|summarize|break|hold|swap|skip|throw|hang|plan|focus|reach|wrap|redo|rename|mention|follow|confirm|order|print|scan|cover|switch|combine|center|highlight|draft|work|play|hire|spend|watch"

    /// "you know" and "I mean" with no commas around them.
    private static func dropBareAsides(_ text: String) -> String {
        var out = text
        let someone = #"(?:i|we|you|they|he|she|it|who|that|which|nobody|everyone|people)"#
        // Between a subject and its verb, or after a verb that cannot take it: "we should you know push".
        out = sub(#"\b("# + someone + #"\s+(?:should|can|could|will|would|might|must|can't|won't|shouldn't|is|was|are|were|am|have|has|just)|i'd|i'll|we'd|we'll|they'll|they'd|he'll|she'll|it'll|it's|that's|he's|she's|i'm|we're|they're|let's|instead of|(?:is|was|are|were)(?<!\b(?:what|how|all|that)\s(?:is|was|are|were))),?\s+(?:you know|i mean),?\s+(?!(?:what|how|who|why|where|when|about|it[.,!?])\b)"#, "$1 ", out)
        out = sub(#"\b(for|until we|until i|but we|and we|because we|so we),?\s+you know,?\s+(?!(?:what|how|who|why|where|when|about|that|the|it)\b)"#, "$1 ", out)
        out = sub(#"\b(and|but|because|so),?\s+you know,?\s+(?=(?:nobody|maybe|probably|honestly|i'm|i'll|i've|half|if|then|we|there's|there)\b)"#, "$1 ", out)
        // "and you know, the rest": the comma after it says it is a filler.
        out = sub(#"\b(and|but|because|so),?\s+you know,\s+(?=[\w'])"#, "$1 ", out)
        // "but I mean we almost left"; "and I mean it" and "I mean the blue one" stay.
        out = Rewrite.sub(#"((?:^|[.!?]\s+)(?:(?:so|well|oh|okay|yeah),?\s+)?|\b(?:and|but|because|so|which)\s+)i mean,?\s+(?=(?:i|i'm|i'd|i'll|i've|we|we're|we've|he|he's|she|she's|they|they're|it's|that's|you|you're|nobody|if|maybe|my|there's|honestly)\b)"#, out) { m in
            let first = m[1].isEmpty || m[1].last(where: { !$0.isWhitespace }).map { ".!?".contains($0) } == true
            return m[1] + (first ? "\u{2}" : "")
        }
        // \u{2} marks a word that now opens a sentence.
        return Rewrite.sub(#"\x{2}(.)"#, out) { $0[1].uppercased() }
    }

    private static func dropOpeners(_ text: String) -> String {
        // "So far", "So much", "So do I" and the like mean something.
        let so = #"so(?:,|(?!\s+(?:far|long|much|many|that|do|does|did|am|is|are|be|few|little|soon|close|good|what|sorry|glad|happy|excited|cool|nice|true|on)\b))"#
        let opener = #"(?:"# + so + #"|okay,|ok,|okay(?=\s+so\b)|ok(?=\s+so\b)|oh,(?:\s+and\b)?|oh(?=\s+and\b)|well,|(?:well|oh)(?=\s+(?:i|i'm|i've|i'd|we|we're|the|you|he|she|it|it's|they|if|let's|can|so)\b)|you know,|i mean,|like,|alright,|all right,)"#
        let regex = Rewrite.regex(#"(^|[.!?]\s+)((?:"# + opener + #"\s+)+)([^.!?]*)"#)
        let ns = text as NSString
        var out = "", last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let rest = ns.substring(with: m.range(at: 3))
            // "Okay, thanks." and "Well, sure." are whole replies: the opener sets the tone.
            guard rest.split(separator: " ").count > 3 else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + ns.substring(with: m.range(at: 1))
            out += TextCleanup.capitalizeFirst(rest)
            last = m.range.upperBound
        }
        return out + ns.substring(from: last)
    }

    // MARK: Self-corrections

    private static let day = "(?:mon|tues|wednes|thurs|fri|satur|sun)day|today|tonight|tomorrow"
    private static let month = "january|february|march|april|june|july|august|september|october|november|december"
    private static let number = #"[$€£]?\d[\d,.:]*\d%?|\d%?|(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand)(?:[ -](?:one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty|fifty|hundred|thousand))*"#
    private static let cue = #"(?:oh\s+)?(?:no,?\s+wait|wait,?\s+no|oh wait|no,?\s+sorry|sorry|i mean|no,?\s+make (?:it|that)|make that|actually no|no,?\s+actually|scratch that)"#

    /// A number, a date's day ("22nd") or a version ("2.14").
    private static let amount = #"\d{1,2}(?:st|nd|rd|th)|"# + number
    /// What says that a bare number replaces the one before it.
    private static let again = #"(?:oh\s+)?(?:no,?\s+wait|wait,?\s+no|oh wait|no,?\s+sorry|sorry|(?:actually|no|sorry|wait),?\s+make (?:it|that)|make that|scratch that)"#

    /// Only when the same kind of thing is said again: a day for a day, a number for a number.
    private static func settleCorrections(_ text: String) -> String {
        var out = text
        let lead = #"(?:(?:on|at|by|for|in|to|until)\s+)?"#
        for kind in [day, month] {
            out = sub(#"\b(?:"# + kind + #")[,.?]?\s+"# + cue + #"[,.]?\s+"# + lead + #"("# + kind + #")\b"#, "$1", out)
        }
        // "ten, sorry, eleven"; "two boxes, sorry, three boxes"; "10 AM, no wait, 11 AM".
        out = sub(#"(?<![\w.,$:])(?<!\bpoint )(?:"# + number + #")((?:\s+[a-z]+)?)[,.]?\s+"# + cue + #"[,.]?\s+"# + lead + #"("# + number + #")\1(?![\w:]| point\b)"#, "$2$1", out)
        guard Rewrite.matches(cue + #"|\bwait\b|\bmake (?:it|that)\b"#, out) else { return out }
        // The words in front are said again: "Node 20, sorry, Node 22"; "November 2nd. Sorry, November 3rd".
        out = sub(#"(?<![\w.,$:'-])((?:[a-z][\w'&-]*\s+){1,3})(?:"# + amount + #")[,.?]?\s+(?:"# + cue + #")[,.]?\s+\1("# + amount + #")(?![\w:]| point\b)"#, "$1$2", out)
        // Only the number is said again: "10 a.m. Sorry, ten thirty."; "15 seconds. Actually, make it 20."
        let unit = #"((?:\s+(?!and\b|or\b|but\b|to\b|sorry\b|no\b|wait\b|make\b|actually\b)(?:[ap]\.m\.|[a-z]+)){1,3}?)"#
        let ends = #"(?=\s*(?:[,;!?]|\.(?!\d)|$)|\s+(?:and|because|so|if|when|per|on|at|in|for|please|instead)\b)"#
        out = sub(#"(?<![\w.,$:])(?<!\bpoint )(?:"# + number + #")"# + unit + #"[,.]?\s+(?:"# + again + #")[,.]?\s+("# + number + #")"# + ends, "$2$1", out)
        out = sub(#"\b([ap]\.m\.)\."#, "$1", out)
        // Versions: "2.14, wait 2.15".
        out = sub(#"(?<![\w.])\d+(?:\.\d+)+,?\s+(?:no,?\s+)?wait,?\s+(?:no,?\s+)?(\d+(?:\.\d+)+)(?![\w])"#, "$1", out)
        return out
    }

    private static func sub(_ pattern: String, _ template: String, _ text: String, unless: String? = nil) -> String {
        guard let unless else { return Rewrite.sub(pattern, template, text) }
        let regex = Rewrite.regex(pattern)
        let ns = text as NSString
        var out = "", last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // "to like, " and "would like, " can be the verb.
            if Rewrite.regex(unless).firstMatch(in: ns.substring(with: m.range), range: NSRange(location: 0, length: m.range.length)) != nil { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += regex.replacementString(for: m, in: text, offset: 0, template: template)
            last = m.range.upperBound
        }
        return out + ns.substring(from: last)
    }
}
