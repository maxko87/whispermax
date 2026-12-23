import Foundation

/// Part of "Clean up what I say": more things said to a coding assistant that are written differently than
/// they are said: paths, brackets and operators, React hooks, function names, addresses the speech model
/// broke in two. Runs before `WrittenForms`. Every rule needs a sign that code or an address was meant.
enum SpokenCode {
    private static let ext = "py|tsx?|jsx?|mjs|json|ya?ml|toml|md|txt|csv|sql|html|s?css|swift|go|rs|rb|java|kt|cpp|php|sh|env|lock|log|pdf|xml|ini|conf|ipynb|plist"
    private static let tld = "com|org|net|io|ai|dev|app|co|edu|gov|us|uk|ca|me|xyz|sh|tech"
    private static let cue = #"\b(?:slash|dash|underscore|equals|semicolon|asterisks?|hash ?tag|(?:open|close|left|right) (?:paren\w*|brac\w+|curly|angle|square)|use (?:effect|state|memo|callback|ref|context|reducer|query)|geek|jeek|pseudo|dock|docks|cursor|functions?|methods?|hooks?|helper|\w+(?:\.| dot )[a-z]+ (?:date|id|name|count|type|time|url|key|at))\b|\. [A-Z]?[a-z]+ at [\w-]+\.(?:"# + tld + #")\b|\.(?:env|jit|git)|vike\.|react query|ampersand|tilde|backslash|\bpipe\b|\bchmod|\bcolon\b|read me dot|\w dot \w|\w\.\w+ dot"#

    /// "slash search question mark q equals shoes": before the question mark is taken for the end of a sentence.
    static func queries(_ text: String) -> String {
        guard Rewrite.matches(#"\b(?:question mark|exclamation (?:point|mark) (?:\w+ )?equals)\b"#, text) else { return text }
        var text = Rewrite.sub(#"(?<=\w) exclamation (?:point|mark) (double |triple |equals )?equals (?=[\w"'])"#, text) { m in m[1].isEmpty ? " != " : " !== " }
        text = Rewrite.sub(#"(?<=\w) question mark question mark (?=[\w"'\[{])"#, " ?? ", text)
        text = Rewrite.sub(#"\b([a-z]\w*) question mark dot ([a-z]\w*)"#, "$1?.$2", text)
        return Rewrite.sub(#"\s+question mark\s+(\w+)\s+equals\s+(\w+)((?:\s+(?:and|ampersand)\s+\w+\s+equals\s+\w+)*)"#, text) { m in
            "?" + m[1].lowercased() + "=" + m[2].lowercased() + Rewrite.sub(#"\s+(?:and|ampersand)\s+(\w+)\s+equals\s+(\w+)"#, "&$1=$2", m[3]).lowercased()
        }
    }

    static func write(_ text: String) -> String {
        guard Rewrite.matches(cue, text) else { return text }
        return names(symbols(paths(addresses(shell(text)))))
    }

    /// "contact Priya at priya. Raman at northwind.io": the dot in the name was taken for a full stop.
    private static func addresses(_ text: String) -> String {
        var out = Rewrite.sub(#"\b(at|to|is|email|cc|address|contact|from|and|or)(:?\s+)([a-z]{2,})\.\s+([a-z]{2,}) at ((?:[\w-]+\.)+(?:"# + tld + #"))\b"#, text) { m in
            m[1] + m[2] + (m[3] + "." + m[4] + "@" + m[5]).lowercased()
        }
        out = Rewrite.sub(#"^\s*([a-z]{2,})\.\s+([a-z]{2,}) at ((?:[\w-]+\.)+(?:"# + tld + #"))\b[.]?\s*$"#, out) { m in (m[1] + "." + m[2] + "@" + m[3]).lowercased() }
        // "in.env.local", "make sure.jitignore"
        out = Rewrite.sub(#"(?<=[a-z])\.(env(?:\.\w+)?|[jg]itignore)\b"#, out) { m in " ." + m[1].lowercased().replacingOccurrences(of: "jit", with: "git") }
        return Rewrite.sub(#"\bvike\.(?=config\b)"#, "vite.", out)
    }

    /// "supabase slash functions slash send dash email slash index.ts": two slashes, or one before a file name.
    private static func paths(_ text: String) -> String {
        guard Rewrite.matches(#"\bslash\b"#, text) else { return text }
        let word = #"[a-z0-9_.@-]+(?:\s+(?:dash|underscore)\s+[a-z0-9_-]+)*"#
        func path(_ s: String) -> String {
            var s = s
            for (said, mark) in [("slash", "/"), ("dash", "-"), ("underscore", "_"), ("dot", ".")] { s = Rewrite.sub(#"\s+"# + said + #"\s+"#, mark, s) }
            s = Rewrite.sub(#"\bsuper ?base\b"#, "supabase", s)
            return Rewrite.matches(#"/(?:Dockerfile|Makefile|README)"#, s) ? s : s.lowercased()
        }
        let small = #"(?!(?:dot|tilde|the|a|an|in|to|of|and|or|at|from|is|on|into|file|folder|path|with|for|open|edit|look|check|see|run|cd|prices?|we|i|it)\s+slash\b)"#
        var out = Rewrite.sub(#"\b"# + small + "(" + word + #"(?:\s+slash\s+"# + word + #")+(?:\s+dot\s+|\.)(?:"# + ext + #"))\b"#, text) { m in path(m[1]) }
        out = Rewrite.sub(#"\b((?:branch|folder|directory|path|repo|package|scope)(?:,?\s+(?:called|named|is|at|to))?\s+)("# + word + #"(?:\s+slash\s+"# + word + #")+)\b"#, out) { m in m[1] + path(m[2]) }
        // "every import at slash points": the "@/" shortcut.
        return Rewrite.sub(#"\bat slash (?=(?:points?|maps?|resolves?|alias\w*|imports?|is|works?)\b)"#, "@/ ", Rewrite.sub(#"\b(from|import) at slash (?=[a-z])"#, "$1 @/", out))
    }

    private static func symbols(_ text: String) -> String {
        var out = text
        let pairs = [(#"paren\w*"#, "(", ")"), (#"(?:curly )?(?:brace|curly bracket|curly)s?"#, "{", "}"), (#"square brackets?"#, "[", "]"), (#"angle(?:d)? brackets?"#, "<", ">"), (#"brackets?"#, "[", "]")]
        for (name, open, close) in pairs where Rewrite.matches(#"\b(?:close|closed|right|end) "# + name + #"\b"#, out) {
            out = Rewrite.sub(#",?\s*\b(?:open|left) "# + name + #"\b[,.]?\s*([^.!?]{0,60}?)[,.]?\s*\b(?:close|closed|right|end) "# + name + #"\b"#, out) { m in
                let inner = m[1].trimmingCharacters(in: .whitespaces)
                // \u{6}: a bracket that was said, not one that was there.
                let inType = open == "<" && Rewrite.matches(#"\b(?:array|list|map|set|promise|record|optional|vec|option|result|partial|observable|state|ref)$"#, String(out[..<(out.range(of: m[0])?.lowerBound ?? out.startIndex)]))
                if open == "<", !inType, let tag = Rewrite.matches(#"^\w+ slash$"#, inner) ? inner.dropLast(6) : nil { return " <" + tag.prefix(1).uppercased() + tag.dropFirst() + " />" }
                return (inType ? "" : " ") + (open == "(" ? "\u{6}" : "") + open + operators(inner, code: true) + close
            }
            out = out.trimmingCharacters(in: .whitespaces)
        }
        out = operators(out, code: false)
        out = Rewrite.sub(#"(?:\$|\bdollar)(?: sign)?\s*(?=\{)"#, "\\$", out)
        out = Rewrite.sub(#"\b(?:double asterisks?|asterisk asterisk)\s+(\w+(?: \w+)?)\s+(?:double asterisks?|asterisk asterisk)\b"#, "**$1**", out)
        // The whole dictation is an operator.
        out = Rewrite.sub(#"^\s*(?:triple equals|equals equals equals)[.]?\s*$"#, "===", out)
        out = Rewrite.sub(#"^\s*(?:double equals|equals equals)[.]?\s*$"#, "==", out)
        // "const x equals 5 semicolon"
        out = Rewrite.sub(#"\b(const|let|var) ([a-z]\w*) equals ([^\s,;.]+|"[^"]*")(?:,?\s+semicolon\b|(;))?"#, out) { m in
            m[1].lowercased() == "let" && !Rewrite.matches(#"\bsemicolon\b|;"#, m[0]) ? m[0] : m[1].lowercased() + " " + m[2] + " = " + m[3] + (Rewrite.matches(#"\bsemicolon\b|;"#, m[0]) ? ";" : "")
        }
        // "the hashtag eng dash infra channel"
        out = Rewrite.sub(#"\bhash ?tag ([a-z0-9]+(?: (?:dash|underscore) [a-z0-9]+)+)"#, out) { m in "#" + m[1].lowercased().replacingOccurrences(of: " dash ", with: "-").replacingOccurrences(of: " underscore ", with: "_") }
        out = Rewrite.sub(#"\bhash ?tag ([a-z0-9]+)(?= channel\b)"#, out) { m in "#" + m[1].lowercased() }
        // "hashtag launch day", up to where the phrase ends.
        out = Rewrite.sub(#"(?<!\b(?:a|the|that|this|our|my|same|one|each|every|new|of|conference|campaign|event|trending|wedding|official|brand|company|team) )\bhash ?tag (?!(?:was|is|were|are|for|that|we|on|in|to|or|and|i|you|it|has|had|gets?|got|with|from|goes|went|did|does|will|can|could|should|of|at|again|too|yet|there|here|instead|please)\b)([a-z0-9]+(?: (?!and\b)[a-z0-9]+){0,2})(?=\s*(?:[,.!?]|$|\band\b|\bhash ?tag\b))"#, out) { m in "#" + m[1].lowercased().replacingOccurrences(of: " ", with: "") }
        return out
    }

    /// "count triple equals zero"; single words such as "equals" only between brackets.
    private static func operators(_ text: String, code: Bool) -> String {
        var out = text
        for (said, mark) in [(#"triple equals|equals equals equals"#, "==="), (#"(?:not|bang) (?:double equals|equals equals)|bang equals"#, "!=="), (#"(?:ampersand ampersand|double ampersand)"#, "&&"), (#"(?:double pipe|pipe pipe)"#, "||"),
                             (#"greater than (?:sign )?(?:or )?equals(?: to)?"#, ">="), (#"less than (?:sign )?(?:or )?equals(?: to)?(?: sign)?"#, "<=")] {
            out = Rewrite.sub(#"(?<=[\w)\]]) (?:"# + said + #") (?=[\w(\[{"'!-])"#, " " + mark + " ", out)
        }
        // "() equals greater than null"
        out = Rewrite.sub(#"(?<=\)) (?:equals greater than(?: sign)?|fat arrow|arrow)(?= )"#, " =>", out)
        out = Rewrite.sub(#"\bbackslash ([nt])\b"#, out) { m in "\\" + m[1].lowercased() }
        let quoted = #"quote (\S+(?: \S+){0,3}?) (?:close |end |un)?quote\b"#
        out = Rewrite.sub(#"(?<=[=<>|&?] )"# + quoted, #""$1""#, out)
        guard code else { return out }
        out = Rewrite.sub(#"\b"# + quoted, #""$1""#, out)
        out = Rewrite.sub(#"(?<=\w) double equals (?=[\w"'])"#, " == ", out)
        out = Rewrite.sub(#"(?<=\w) equals (?=[\w"'])"#, " = ", out)
        out = Rewrite.sub(#"(?<=\w) dot (?=[a-z])"#, ".", out)
        return Rewrite.sub(#"(?<=[=<>] )zero\b"#, "0", out)
    }

    private static let program = "git|docker|npm|npx|yarn|pnpm|pip|brew|curl|grep|ls|rm|cp|mv|chmod|sudo|kubectl|python3?|node|cargo|swift|tar|ssh|scp|make|terraform|aws|pytest|kill|uvicorn|cat|tail|head|sort|find|export|jq|psql|ffmpeg|rsync"

    /// Things only said to a terminal, and numbers with dots.
    private static func shell(_ text: String) -> String {
        // "V2 dot 3 dot 1", "10 dot 0 dot 0 dot 12"
        var out = Rewrite.sub(#"\b(v ?)?(\d+)((?: dot \d+)+)\b"#, text) { m in m[1].lowercased().trimmingCharacters(in: .whitespaces) + m[2] + m[3].replacingOccurrences(of: " dot ", with: ".", options: .caseInsensitive) }
        out = Rewrite.sub(#"(?i)\b(ssh (?:into |to )?)([a-z]\w*) at (\d+\.\d+\.\d+\.\d+)"#, "$1$2@$3", out)
        out = Rewrite.sub(#"\b(\d+\.\d+\.\d+\.\d+) colon (\d+)((?: slash \w+)*)"#, out) { m in m[1] + ":" + m[2] + m[3].replacingOccurrences(of: " slash ", with: "/", options: .caseInsensitive) }
        out = Rewrite.sub(#"\bt\.?s\.? ?config(?=\s+dot json|\.json)"#, "tsconfig", out)
        out = Rewrite.sub(#"(^|\s)dot (github|vscode|claude|config|ssh|aws|next|git|husky|circleci|cursor|devcontainer|local) slash "#, out) { m in m[1] + "." + m[2].lowercased() + " slash " }
        // "dash dash since equals 2026"
        out = Rewrite.sub(#"(?:dash dash|--) ?([a-z][a-z-]*) equals (\S+)"#, out) { m in "--" + m[1].lowercased() + "=" + m[2] }
        out = Rewrite.sub(#"\bread ?me dot md\b"#, "README.md", out)
        out = Rewrite.sub(#"\bdot ds(?: underscore |_)store\b"#, ".DS_Store", out)
        out = Rewrite.sub(#"\bhead tilde (one|two|three|\d)\b"#, out) { m in "HEAD~" + (["one": "1", "two": "2", "three": "3"][m[1].lowercased()] ?? m[1]) }
        out = Rewrite.sub(#"\b(dash dash|--) ?one line\b"#, "$1 oneline", out)
        out = Rewrite.sub(#"\bchmod plus x\b"#, "chmod +x", out)
        out = Rewrite.sub(#"\bkill dash (\d+)\b"#, "kill -$1", out)
        // "slash signup?ref=newsletter"
        out = Rewrite.sub(#"(^|\s)((?:slash [\w-]+ ){0,3}slash )(?=[\w-]+\?\w+=)"#, out) { m in m[1] + m[2].lowercased().replacingOccurrences(of: "slash ", with: "/").replacingOccurrences(of: " ", with: "") }
        // "feat colon add CSV export"
        out = Rewrite.sub(#"(?<!\brun )\b(feat|fix|chore|docs|refactor|perf|ci|test|build|style)((?: open paren\w* [\w-]+ close paren\w*)?) colon (?=[a-z])"#, out) { m in
            m[1].lowercased() + (m[2].isEmpty ? "" : "(" + m[2].split(separator: " ")[2].lowercased() + ")") + ": "
        }
        guard Rewrite.matches(#"\b(?:"# + program + #")\b"#, out) else { return out }
        // "tar dash XZF": letters said one by one
        out = Rewrite.sub(#"\b((?:"# + program + #")\b[^.!?]*?) dash ((?-i:[A-Z]{2,4}))\b"#, out) { m in m[1] + " -" + m[2].lowercased() }
        out = Rewrite.sub(#"\b((?:p?npm|yarn)(?: run)? [a-z]+) colon ([a-z]+)\b"#, out) { m in (m[1] + ":" + m[2]).lowercased() }
        out = Rewrite.sub(#"\bdash m quote (.+?) (?:end ?|un ?|close )?quote\b"#, #"-m "$1""#, out)
        out = Rewrite.sub(#"\b((?:pytest|uvicorn|psql|rsync|scp|tail|find|cat|sort|ffmpeg|jq)\b[^.!?]*?) dash ([a-z])\b(?!')"#, out) { m in m[1] + " -" + m[2].lowercased() }
        out = Rewrite.sub(#"\b((?:pytest|uvicorn|psql|rsync|scp|tail|find|cat|sort|ffmpeg|jq)\b[^.!?]*?) dash ([a-z])\b(?!')"#, out) { m in m[1] + " -" + m[2].lowercased() }
        return Rewrite.sub(#"(?<=\w) pipe (?=(?:grep|jq|head|tail|wc|sort|uniq|xargs|less|sed|awk|tee|pbcopy)\b)"#, " | ", out)
    }

    /// Function and property names, once it is clear from a file or a language that this is code.
    private static func identifiers(_ text: String) -> String {
        // "billing.t's"
        var out = Rewrite.sub(#"(?<=\w\.)([tj])'s\b"#, "$1s", text)
        // "the calculate prorated amount function", where a file or a language was named.
        if Rewrite.matches(#"\w(?:\.| dot )(?:tsx?|jsx?|mjs|swift|java|kt)\b|\b(?:javascript|typescript|react|swift|java|kotlin|next\.?js|node)\b"#, out) {
            out = Rewrite.sub(#"\b(the|a|my|our|this|that|called|named) ((?:"# + verb + #")(?: [a-z]+){1,3}) (?=(?:function|method|hook|helper|handler)\b)"#, out) { m in
                let w = m[2].lowercased().split(separator: " ").map(String.init)
                return Rewrite.matches(#"\b(?:the|a|an|to|of|for|in|new|old)\b"#, m[2]) ? m[0] : m[1] + " " + w[0] + w.dropFirst().map(\.capitalized).joined() + " "
            }
            // "plan.start date"
            out = Rewrite.sub(#"\b([a-z]\w*)(?:\.| dot )([a-z]+) (date|id|name|count|type|time|url|key|at)\b"#, out) { m in
                Rewrite.matches(#"^(?:"# + ext + "|" + tld + #")$"#, m[2]) ? m[0] : m[1] + "." + m[2] + m[3].prefix(1).uppercased() + m[3].dropFirst().lowercased()
            }
            out = Rewrite.sub(#"\b(returns?|returned|returning|is|gives?|shows?|get|getting|or|be|to) NAND\b"#, "$1 NaN", out)
        }
        return out
    }

    /// What can only be put together once names and files are written: "console.log (error)".
    static func join(_ text: String) -> String {
        var out = identifiers(text)
        if out.contains("\u{6}") {
            // "handle submit ()", "array dot map ()"
            out = Rewrite.sub(#"\b((?:handle|get|set|fetch|on|use|is|has|load|save|create|update|delete|render|parse|format|validate|send|reset|toggle|open|close|init|start|stop|clear|add|remove)(?: [a-z]+){1,2}) \x{6}\(\)"#, out) { m in
                let w = m[1].lowercased().split(separator: " ").map(String.init)
                if m[1].contains(where: \.isUppercase) { return m[1] + "()" }
                return Rewrite.matches(#"\b(?:the|a|an|to|of|for|in|with|it|and|this|called|named|spelled|function)\b"#, m[1]) ? m[0] : w[0] + w.dropFirst().map(\.capitalized).joined() + "()"
            }
            out = Rewrite.sub(#"\b([a-z]\w*(?: dot [a-z]\w*)+) ?(?=\x{6}\()"#, out) { m in m[1].replacingOccurrences(of: " dot ", with: ".", options: .caseInsensitive) }
            out = Rewrite.sub(#"\b(\w+\.\w+|\w+_\w+|(?-i:[a-z]+[A-Z]\w*)|print|len|str|int|range|require|typeof|println|printf) \x{6}\((?=[^)]*\))"#, "$1(", out)
            out = Rewrite.sub(#"(?<=\w\()ID(?=\))"#, "id", out)
            out = Rewrite.sub(#"\b(\w+) \x{6}\(\)(?=[.,?! ]|$)(?! =>)"#, out) { m in ["function", "just", "with", "of", "the", "a", "and", "to", "type", "is", "as", "an", "empty"].contains(m[1].lowercased()) ? m[0] : m[1] + "()" }
            out = out.replacingOccurrences(of: "\u{6}", with: "")
        }
        out = Rewrite.sub(#"\bprocess(?: dot | ?\.)env(?: dot |\.)([a-z]\w*)"#, out) { m in "process.env." + m[1].uppercased() }
        // "export api_url equals http://localhost:4000"
        out = Rewrite.sub(#"\b(export|set) ([a-z]+(?:_[a-z0-9]+)+) equals (\S+)"#, out) { m in m[1] + " " + m[2].uppercased() + "=" + m[3] }
        out = Rewrite.sub(#"\b(const|let|var) (\w+) equals (?=[\[({"'])"#, "$1 $2 = ", out)
        out = Rewrite.sub(#"(?<=[\w~]/)dot (?=[a-z])"#, ".", out)
        return Rewrite.sub(#"(-m venv) dot venv\b"#, "$1 .venv", out)
    }

    private static let gitWord = "push|pull|stash|commit|rebase|checkout|merge|status|diff|switch|fetch|clone|reset|log(?= dash)"
    private static let hook = "layout effect|effect|state|memo|callback|ref|context|reducer|query|router|params|search params|pathname|debounce|form|selector|dispatch|mutation|transition"
    private static let verb = "get|set|fetch|handle|calculate|compute|create|update|delete|remove|parse|format|render|validate|load|save|send|is|has|use|build|find|make|check|add|on"

    private static func names(_ text: String) -> String {
        var out = Rewrite.sub(#"\b(?:geek|jeek)\s+(?=(?:"# + gitWord + #")\b(?!\s+(?:for|to get|towards?|from|back)\b))"#, "git ", text)
        out = Rewrite.sub(#"\bpseudo\s+(?=(?:apt|npm|rm|systemctl|service|chmod|chown|make|docker|reboot|brew|pip|su)\b)"#, "sudo ", out)
        // "the use effect hook", "wrap it in use callback"
        let camel = { (m: [String]) in "use" + m[1].split(separator: " ").map { $0.capitalized }.joined() }
        out = Rewrite.sub(#"\buse (?:the )?("# + hook + #")(?=\s+(?:hooks?|calls?|cleanup|dependenc\w+|runs|fires|callback|setter|import)\b)"#, out, camel)
        out = Rewrite.sub(#"(?<=\b(?:the|a|that|this|in|into|with|inside|second|first|another|your|my|our|called|named) )use ("# + hook + #")\b"#, out, camel)
        out = Rewrite.sub(#"^\s*use ("# + hook + #")[.]?\s*$"#, out, camel)
        // "review my dock": people read and share documents, not docks.
        out = Rewrite.sub(#"\b((?:review|edit|share|shared|proofread|comment on|commented on|reviewed|edited|drafted|draft|link|linked|read)\s+(?:my|the|your|this|that|our|their|his|her|a)\s+(?:\w+\s+)?)(dock)(s?)(?=\s*[.,?!]|$|\s+(?:today|tomorrow|before|when|and|please|by|this|if|so|again|with|tonight|now|i|we|that|later|once|first)\b)"#, "$1doc$3", out)
        out = Rewrite.sub(#"\b((?:check|in|see|per|from|read|update) the )docks(?=\s+(?:for|say|says|on|about|i|we|they|page|site|and see)\b|[,.?!]|$)(?=.*\b(?:api|code|config\w*|install\w*|function|version|feature|setup|endpoint|library|error|team|syntax|flags?|how)\b)"#, "$1docs", out)
        return Rewrite.sub(#"\breact query\b"#, "React Query", out)
    }
}
