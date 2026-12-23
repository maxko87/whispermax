import Foundation

/// Part of "Clean up what I say": marks and line breaks said by name ("new paragraph", "question
/// mark"). Most of these words also mean something else ("a new line of shoes", "the trial period"),
/// so each needs a sign that the mark was meant.
enum SpokenMarks {
    private static let trigger = #"\b(?:new ?line|next line|new paragraph|next paragraph|question mark|exclamation (?:mark|point)|open quotes?|bullet point|smiley face)\b|\bcomma\b.*\bcomma\b"#
    /// After one of these it is a thing, not a command.
    private static let thing = #"(?<!\b(?:a|an|the|this|that|another|each|every|one|any|entire|whole|my|our|your|his|her|their|its|first|second|last|brand|some|no|per|big|huge|giant|with|of|product|adds?|insert|start|create|as)\s)"#

    static func write(_ text: String) -> String {
        guard Rewrite.matches(trigger, text) else { return text }
        var out = text
        // Someone who says "new line" says the commas too.
        let dictating = Rewrite.matches(thing + #"\bnew ?(?:line|paragraph)\b(?!-|\s+(?:of|for|that|which|is|was|items?|characters?|in|at|between|after|before|on|to|please)\b)"#, out)
            || Rewrite.matches(#"\bcomma\b.*\bcomma\b"#, out)
        if dictating {
            out = Rewrite.sub(#"[,.]?\s+"# + thing + #"(comma|period|full stop|colon|semicolon)\b[,.]?(?!\s+(?:of|for|is|was|key|separated|splice)\b)"#, out) {
                ["comma": ",", "period": ".", "full stop": ".", "colon": ":", "semicolon": ";"][$0[1].lowercased()] ?? $0[0]
            }
        }
        out = Rewrite.sub(#"[,.]?\s+"# + thing + #"question mark\b[.?,]?(?=\s*$|\s+(?:new|next)\b|\s+[A-Z])"#, "?", out)
        out = Rewrite.sub(#"[,.]?\s+"# + thing + #"exclamation (?:mark|point)\b[.!,]?(?=\s*$|\s+(?:new|next)\b|\s+[A-Z])"#, "!", out)
        out = Rewrite.sub(#",?\s*\bopen quotes?\b[,.]?\s*(.+?)[,.]?\s*\b(?:close|end|un) ?quotes?\b"#, " \u{201C}$1\u{201D}", out)
        out = Rewrite.sub(#"[,.]?\s+"# + thing + #"smiley face\b[.]?(?=\s*$)"#, " \u{5})", out)
        let after = #"(?!-|\s+(?:of|for|that|which|is|was|items?|characters?|in|at|between|after|before|on|to|please)\b)"#
        out = Rewrite.sub(#"(^|\s*\S+?)([,.;:!?]?)\s*"# + thing + #"\b(?:new ?|next )(line|paragraph)\b"# + after + #"[,.;:]?\s*(\S?)"#, out) { m in
            let paragraph = m[3].lowercased() == "paragraph"
            var mark = m[2]
            // "Milk, new line, eggs": the comma was only the pause. "Hi Ravi, new paragraph" keeps it.
            if mark == ",", !Rewrite.matches(#"^\s*(?:hi|hey|hello|dear|thanks|thank you|best|regards|cheers|sincerely|love)\b[^.!?]{0,40}$"#, String(out.prefix(upTo: out.range(of: m[0])?.lowerBound ?? out.startIndex)) + m[1]) { mark = paragraph ? "." : "" }
            if paragraph, mark.isEmpty, m[1].last?.isLetter == true { mark = "." }
            return m[1] + mark + (paragraph ? "\n\n" : "\n") + m[4].uppercased()
        }
        // A mark ended the sentence before.
        out = Rewrite.sub(#"([?!]\s+)([a-z])"#, out) { $0[1] + $0[2].uppercased() }
        // Bullets, once each has its own line.
        out = Rewrite.sub(#"(^|\n)\s*bullet point\b[,:]?\s*(\S?)"#, out) { $0[1] + "- " + $0[2].uppercased() }
        return out
    }
}
