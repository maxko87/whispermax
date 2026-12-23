import Foundation

/// Part of "Clean up what I say": corrections that say outright what they take back ("on second
/// thought", "let me rephrase", "never mind that last part"), and sentences dropped in the middle for
/// a new one ("I was going to, actually, let's just cancel"). `SpokenCorrections` does the rest.
enum SpokenTakebacks {
    private static let cue = Rewrite.regex(#"never ?mind|rephrase|second thought|\bmore like\b|\bi meant\b|\bnot [\w' ]+, (?:sorry|i mean|no|actually)\b|\blet's\b|how about|what if|\bwait\b|hold on|you know what|the day (?:after|before)|\b(?:no|sorry|actually),?\s+(?:it's|they're|that's)\b|that last\b"#)

    static func settle(_ text: String) -> String {
        guard cue.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil else { return text }
        var out = text
        // "Please call me tonight. Actually, never mind that last part." Something has to be left.
        out = Rewrite.sub(#"(?<=[.?!] )[^.?!]+[.?!]\s+(?:(?:actually|sorry|wait|no|oh),?\s+)*(?:never ?mind|scratch|strike|forget) that last (?:part|bit|sentence|line|one)[.!]?(?=\s|$)"#, "", out).trimmingCharacters(in: .whitespaces)
        // "I think the problem is the database. Let me rephrase: the problem is how we query it."
        out = Rewrite.sub(start + #"[^.?!]+[.,]\s+"# + soft + #"let me rephrase(?: that)?[:,.]\s+(?=(?:the|i|i'm|i'd|we|we're|it|it's|you|they|he|she|there|there's|what|can|could|do|is|let's|please|my|our|this|that)\b)"#, "$1", out)
        // "I'd like the window seat, on second thought, give me the aisle."
        let instead = #"(?:actually,?\s+)?on second thought,?\s+(?=(?:"# + begins + #")\b)"#
        out = Rewrite.sub(start + #"((?:hey|hi|hello|dear|okay|ok)\s+[\w']+,\s+)(?:[^.?!]+,\s+)?"# + instead, "$1$2", out)
        out = Rewrite.sub(start + #"[^.?!]+,\s+"# + instead, "$1", out)
        // "So what I'd, never mind that, just send me the file."
        out = Rewrite.sub(start + #"[^.?!]{1,60},\s+never ?mind(?: that)?,\s+(?=(?:"# + begins + #")\b)"#, "$1", out)
        // "Get some red wine, actually, you know what, get sparkling cider instead."
        out = Rewrite.sub(start + #"([a-z]+)\s[^.?!]{1,60},\s+(?:actually|no|wait|you know what)(?:,?\s+(?:actually|no|wait|you know what))*,?\s+(?=\2\s[^.?!,]*\binstead\b)"#, "$1", out)
        // "I was going to actually let's just cancel", "Do you want to, how about we order pizza?"
        out = Rewrite.sub(start + #"(?:(?:so|well|okay|and|but),?\s+)?(?:i|i'm|i'd|we|we're|we'd|do you|did you|can you|can we|could you|could we|should we|have you|are you)\s(?:(?!(?:if|what|whatever|when|whenever|as|that|how|where|about)\b)[\w']+\s+){0,5}(?:going to|want to|wanted to|need to|like to|trying to|the|a|an|my|your),?\s+(?:(?:actually|wait|no|okay|you know what),?\s+)?(?=let's (?!say\b|call\b)|(?:how about|what if) (?:we|you|i|they|he|she|it|someone)\b)"#, "$1", out)
        // "Have you seen the, wait, is that my charger?" The "wait" is part of what is meant.
        out = Rewrite.sub(start + #"(?:[\w']+\s+){1,7}(?:the|a|an|my|your|our|of|with|for),\s+(?=(?:wait|hold on|you know what),?\s+(?:is|are|do|does|did|can|could|what|where|who|how|why|i|i'll|we|we'll|let's|that's|there's)\b)"#, "$1", out)
        // "The deadline is not Tuesday, I meant to say Wednesday."
        out = Rewrite.sub(#"\bnot [\w'$.:-]+,?\s+(?:sorry,?\s+)?i meant (?:to say )?(?=[\w$])"#, "", out)
        // "Park on Elm Street, not Elm, sorry, Oak Street": the name goes both times it was said.
        out = Rewrite.sub(#"\b(?-i:([A-Z][\w']+)( [A-Z][\w']+)?), not \1(?-i: [A-Z][\w']+)?,\s+(?:sorry|i mean|i meant|no|actually),?\s+(?=(?-i:[A-Z][a-z]))"#, "", out)
        // "about 20 minutes, actually more like 40"
        out = Rewrite.sub(#"([$€£]?\d[\d,.]*\d|[$€£]?\d)(\s[a-z]+)?,?\s+(?:actually|no|well|wait|or),?\s+more like ([$€£]?\d[\d,.]*\d|[$€£]?\d)(?![\d:])(\s[a-z]+)?"#, out) { m in
            m[3] + (m[2].isEmpty ? m[4] : m[4].isEmpty || m[4] == m[2] ? m[2] : m[4].hasPrefix(" " + m[2].dropFirst()) ? m[4] : (["a", "an", "per", "in", "for", "to", "at", "if", "and", "with", "of"].contains(m[4].dropFirst()) ? m[2] + m[4] : m[4]))
        }
        // "The cake should be chocolate, no, let's go with lemon."
        out = Rewrite.sub(#"\b(be|is|get|want|order|have|use|pick|choose|do)\s+[\w'-]+,\s+(?:actually,?\s+no|no|actually|wait),?\s+let's\s+(?:go with|do|make it|say|use)\s+([\w'-]+)(?=[.?!]|$)"#, "$1 $2", out)
        // "The bug is in the checkout page, no, sorry, it's in the login page."
        out = Rewrite.sub(#"\b(in|on|at|under|behind|from|for|with|near|by)\s+[^,.?!]{2,30},\s+(?:(?:no|sorry|wait|actually),?\s+){1,3}(?:it's|they're|that's)\s+(?=\1\s)"#, "", out)
        // "tomorrow, or rather the day after tomorrow"
        out = Rewrite.sub(#"\b(?:today|tomorrow|tonight|yesterday|(?:on )?(?:mon|tues|wednes|thurs|fri|satur|sun)day)(?: morning| afternoon| evening| night)?,?\s+(?:or rather|no|actually|sorry|i mean|make that|wait),?\s+(?=the day (?:after|before)\b)"#, "", out)
        guard out != text else { return text }
        return capitalStarts(out)
    }

    /// The start of a sentence.
    private static let start = #"(^|(?<=[.?!]\s))"#
    private static let soft = #"(?:(?:actually|sorry|wait|no),?\s+)?"#
    /// Words that begin a sentence of its own.
    private static let begins = "just|let's|give|get|make|send|put|keep|leave|book|order|call|tell|ask|go|don't|do|use|add|remove|can|could|please|i|i'll|i'd|i'm|we|we'll|we'd|we're|it|it's|that's|you"

    private static func capitalStarts(_ text: String) -> String {
        Rewrite.sub(#"(^|[.?!]\s+)([a-z])"#, text) { m in m[1] + m[2].uppercased() }
    }
}
