import Foundation

/// Part of "Clean up what I say": writes out things that were spelled aloud ("ops at northwind dot
/// io", "config dot yaml", "512 megs") and software names the speech model splits ("fast API").
/// Each rule needs a sign that the word was not meant literally, such as a real domain ending.
enum WrittenForms {
    private static let tld = "com|org|net|io|ai|dev|app|co|edu|gov|us|uk|ca|me|xyz|so|sh|tech|info|biz|health"
    private static let ext = "py|ts|tsx|js|jsx|mjs|json|yaml|yml|toml|md|txt|csv|tsv|sql|html|css|scss|swift|go|rs|rb|java|kt|cpp|php|sh|env|lock|log|pdf|docx|xlsx|pptx|png|jpg|jpeg|svg|gif|mp4|mp3|wav|zip|gitignore|dockerignore|bashrc|zshrc|xml|ini|conf|cfg|ipynb|plist"
    private static let role = "ops|support|info|hello|hi|sales|billing|admin|team|press|jobs|careers|help|contact|hr|legal|security|accounts|accounting|orders|office|events|feedback|marketing|finance|payroll|noreply|no-reply|returns|service|frontdesk|reception|bookings|reservations|rentals|leasing|membership|donations|volunteer|invoices"

    /// Names of commands the speech model has never seen written: "jit commit", "cube control get pods",
    /// "chimod 755". Only spellings that mean nothing else, or that stand where only a command can.
    static func commandNames(_ text: String) -> String {
        guard Rewrite.matches(#"\b(?:jit|jid|get|git|cube|cubectil|cubicle|kube|npm|npx|dot e\.? n\.? ?v|t'sconfig|all caps)\b|\bch[ie]*mod\s?[0-7+]"#, text) else { return text }
        let sub = "commit|push|pull|switch|status|checkout|rebase|stash|merge|clone|fetch|diff|bisect|blame|cherry-pick|reflog|init|branch|log|reset|revert|add|tag|worktree"
        var out = Rewrite.sub(#"\b(?:jit|jid)\s+(?=(?:"# + sub + #")\b)"#, "git ", text)
        out = Rewrite.sub(#"\b(last|previous|latest|first|a|my|the|new|every|each|that|this|single|empty|undo|squash)\s+get\s+(?=commits?\b(?!\s+(?:access|rights|to)\b))"#, "$1 git ", out)
        out = Rewrite.sub(#"\bget\s+(?=(?:rebase|cherry-pick|reflog|bisect)\b)"#, "git ", out)
        // The whole dictation: "Get status."
        out = Rewrite.sub(#"^\s*(?:get|git|jit)\s+(status|push|pull|diff|log|stash|stash pop|rebase|fetch|checkout|commit|clone|init|blame|bisect|switch main|checkout main|pull origin main|push origin main)[.!]?\s*$"#, out) { "git " + $0[1].lowercased() }
        out = Rewrite.sub(#"\b(?:cubectil|cube ?ctl|kube ?ctl|kube control|kube cuttle|cube (?:control|cuttle|cuddle)(?=\s+(?:get|apply|describe|logs|exec|delete|create|rollout|scale|port-forward|config)\b))\b"#, "kubectl", out)
        out = Rewrite.sub(#"\b(?:chi?mod|chee?mod|ch mod)\s?(\+\s?x|[0-7]{3,4})\b"#, out) { "chmod " + $0[1].replacingOccurrences(of: " ", with: "") }
        out = Rewrite.sub(#"\b(npm|npx|pnpm)\s+(?=(?:run|rundev|install|i|ci|test|start|build|publish|init|audit|update|exec|link|tsc|create)\b)"#, out) { $0[1].lowercased() + " " }
        out = Rewrite.sub(#"\bnpm rundev\b"#, "npm run dev", out)
        out = Rewrite.sub(#"\b(npm run [a-z]+) colon ([a-z]+)\b"#, out) { $0[1].lowercased() + ":" + $0[2].lowercased() }
        out = Rewrite.sub(#"(^|\s)dot e\.? n\.? ?v\b\.?"#, "$1.env", out)
        out = Rewrite.sub(#"\bt'sconfig\b"#, "tsconfig", out)
        // "database underscore URL in all caps", "all caps max underscore retries"
        out = Rewrite.sub(#"\ball caps,?\s+([a-z0-9]+(?:\s+underscore\s+[a-z0-9]+)+)"#, out) { joined($0[1]).uppercased() }
        out = Rewrite.sub(#"\b([a-z0-9]+(?:\s+underscore\s+[a-z0-9]+)+),?\s+(?:in\s+)?all caps\b"#, out) { joined($0[1]).uppercased() }
        return out
    }

    static func write(_ text: String) -> String {
        // The speech model sometimes writes both: "budget/slash 2026".
        let text = SpokenMoney.write(commandNames(SpokenCode.write(Rewrite.sub(#"(?<=[a-z0-9])/slash (?=[a-z0-9])"#, "/", text))))
        guard Rewrite.matches(trigger, text) else { return bareName(SpokenCode.join(text)) }
        var out = commandLine(text)
        // "example dot com", "jane dot doe at": first the domain, then what stands before it.
        out = Rewrite.sub(#"\b(?!(?:a|an|the|this|that|every|another|his|her|their|our|of|former|big|old|late)\s)([a-z0-9-]+)\s+dot\s+(?=(?:[a-z0-9-]+\s+dot\s+)?(?:"# + tld + #")\b)"#, "$1.", out)
        let domain = #"((?:[a-z0-9-]+\.)+(?:"# + tld + #"))\b"#
        // jane dot doe at example.com; jane underscore doe at example.com
        out = Rewrite.sub(#"\b([a-z0-9]+(?:(?:\s+(?:dot|underscore|dash|hyphen|plus)\s+|[._-])[a-z0-9]+)+)\s+at\s+"# + domain, out) {
            joined($0[1]).lowercased() + "@" + $0[2].lowercased()
        }
        out = Rewrite.sub(#"\b("# + role + #"|[a-z]+\d+)\s+at\s+"# + domain, out) { $0[1].lowercased() + "@" + $0[2].lowercased() }
        // One plain word needs a lead-in: "email me at sam at example.com", "send it to dana at example.com".
        out = Rewrite.sub(#"\b((?:e-?mail(?: address)?(?: is|:)?|(?:me|us|him|her|them|out) at|(?:send|sent|forward|forwarded|email|emailed|write|copy|cc|reply)(?: \w+){0,5}? to|reach out to|e-?mails?(?: \w+){0,4}? (?:to|from|for)|cc|address is|it's|contact|ping)\s+)([a-z]+)\s+at\s+"# + domain, out) {
            notLocal.contains($0[2].lowercased()) ? $0[0] : $0[1] + $0[2].lowercased() + "@" + $0[3].lowercased()
        }
        // More addresses in the same list: "max@zinc.com and max at dover.com, or sam at dover.io".
        for _ in 0..<6 {
            let before = out
            out = Rewrite.sub(#"(@(?:[a-z0-9-]+\.)+(?:"# + tld + #")\b(?:,? (?:and|or|plus)|,) )([a-z]+)\s+at\s+"# + domain, out) {
                notLocal.contains($0[2].lowercased()) ? $0[0] : $0[1] + $0[2].lowercased() + "@" + $0[3].lowercased()
            }
            if out == before { break }
        }
        // Nothing but the address: "sam at example.com".
        out = Rewrite.sub(#"^\s*([a-z]+)\s+at\s+"# + domain + #"[.]?\s*$"#, out) {
            notLocal.contains($0[1].lowercased()) ? $0[0] : $0[1].lowercased() + "@" + $0[2].lowercased()
        }
        // https colon slash slash docs.example.com
        out = Rewrite.sub(#"\b(https?)\s+colon\s+(?:slash|/)\s*(?:slash|/)?\s*(?=[a-z0-9])"#, out) { $0[1].lowercased() + "://" }
        // acme.com slash pricing slash teams
        out = Rewrite.sub(#"\b"# + domain + #"((?:\s*(?:forward\s+)?(?:slash|/)\s*[a-z0-9][a-z0-9-]*(?:\s+dash\s+[a-z0-9]+)*)+)"#, out) {
            $0[1].lowercased() + joined(slashed($0[2])).lowercased()
        }
        out = Rewrite.sub(#"(https?://\S+|"# + domain + #"/\S+)\s+question mark\s+(\w+)\s+equals\s+(\w+)"#, out) { $0[1] + "?" + $0[3].lowercased() + "=" + $0[4].lowercased() }
        out = Rewrite.sub(#"\b([a-z0-9]+(?:\s+dash\s+[a-z0-9]+)+)(?=\s+dot\s+(?:"# + ext + #")\b)"#, out) { joined($0[1]).lowercased() }
        out = Rewrite.sub(#"\blocal host(?=\s*(?:colon|:)\s*\d)"#, "localhost", out)
        out = Rewrite.sub(#"\b(https?)\s+(?=localhost\b)"#, out) { $0[1].lowercased() + "://" }
        out = Rewrite.sub(#"\blocalhost\s+colon\s+(\d+)((?:\s+slash\s+[a-z0-9_-]+)*)"#, out) { "localhost:" + $0[1] + slashed($0[2]).lowercased() }
        // src slash components slash button; feature slash dark dash mode
        out = Rewrite.sub(#"\b(?<!\bslash )(source|src|app|api|lib|docs|etc|usr|var|tmp|bin|packages|tests?|components|utils|services|public|assets|scripts|config|feature|feat|fix|bugfix|hotfix|chore|release|refactor|origin|upstream)((?:\s+slash\s+[a-z0-9_.-]+(?:\s+dash\s+[a-z0-9]+)*)+)"#, out) {
            $0[1].lowercased() + joined(slashed($0[2])).lowercased()
        }
        out = Rewrite.sub(#"\bslash\s+((?:var|etc|usr|tmp|home|opt|users|api|dev|bin)(?:\s+slash\s+[a-z0-9_.-]+)*)"#, out) { "/" + slashed($0[1]).lowercased() }
        // cd dot dot slash source
        out = Rewrite.sub(#"\b(?:dot dot slash\s+)+"#, out) { String(repeating: "../", count: $0[0].components(separatedBy: "slash").count - 1) }
        // stripe underscore customer underscore id; "to underscore the point" is a verb.
        out = Rewrite.sub(#"\bunderscore underscore ([a-z0-9]+) underscore underscore\b"#, out) { "__" + $0[1].lowercased() + "__" }
        out = Rewrite.sub(#"\b(?!(?:to|we|i|they|you|he|she|it|that|this|which|should|would|will|can|could|must|and|really|only|just|really)\s+underscore\b(?!.*\bunderscore\b.*\bunderscore\b))(?!(?:the|a|an|its|this|that) underscore (?:in|on|of|to|is|was|for|at|from|and|or|key|character|sign)\b)([a-z0-9]+)((?:\s+underscore\s+(?!(?:the|a|an|this|that|how|why|our|your|his|her|their|my|what)\b)[a-z0-9]+)+)\b"#, out) {
            ($0[1] + $0[2].replacingOccurrences(of: #"\s+underscore\s+"#, with: "_", options: [.regularExpression, .caseInsensitive])).lowercased()
        }
        // dot env, dot env dot local, dot gitignore: files whose name starts with the dot
        out = Rewrite.sub(#"(^|\s|/)dot\s+(env(?:(?:\s+dot\s+|\.)(?:local|example|production|development|test|staging))?|gitignore|zshrc|bashrc|bash_profile|npmrc|nvmrc|dockerignore|prettierrc|eslintrc|editorconfig)\b"#, out) {
            $0[1] + "." + $0[2].lowercased().replacingOccurrences(of: " dot ", with: ".")
        }
        out = Rewrite.sub(#"(\.env)\s+dot\s+(local|example|production|development|test|staging)\b"#, out) { $0[1] + "." + $0[2].lowercased() }
        out = Rewrite.sub(#"\b(in|to|the|of|and|a|into|from|with|our|my|your)\.(env|gitignore)\b"#, "$1 .$2", out)
        // A text file, but only at the end of a path: "/users/sam/notes dot text".
        out = Rewrite.sub(#"(/[\w.-]+)\s+dot\s+text\b"#, "$1.txt", out)
        // config dot yaml, dot env
        out = Rewrite.sub(#"\b([a-z0-9_-]+(?:\.[a-z0-9_-]+)*)\s+dot\s+("# + ext + #")\b"#, out) {
            let name = $0[1], kind = $0[2].lowercased()
            if ["the", "a", "an", "add", "open", "edit", "with", "from", "is", "for", "called", "named", "your", "my", "our", "in", "to", "and", "of", "or"].contains(name.lowercased()) { return name + " ." + kind }
            let plain = name.dropFirst().allSatisfy { !$0.isUppercase }
            return (plain && name.lowercased() != "readme" ? name.lowercased() : name) + "." + kind
        }
        out = Rewrite.sub(#"\b(\d+(?:\.\d+)?)\s+(?:megs|mega ?bytes)\b"#, "$1 MB", out)
        out = Rewrite.sub(#"\b(\d+(?:\.\d+)?)\s+(?:gigs|giga ?bytes)\b"#, "$1 GB", out)
        // "returns 5.02 bad gateway"
        out = Rewrite.sub(#"\b([45])\.(0\d)(?=\s+(?:errors?|bad gateway|not found|status|gateway|responses?|forbidden|service)\b)"#, "$1$2", out)
        out = Rewrite.sub(#"\b((?:camel|pascal|snake|kebab)) case ((?!(?:for|in|when|not|is|names?|naming|variables?|or|and|to|like|style|instead|everywhere|here|please|the|a|on|by|with|keys?|fields?|properties|functions?|as|if|but)\b)[a-z0-9]+(?: [a-z0-9]+){1,4})(?=[.,;!?]|$)"#, out) { cased($0[2], $0[1].lowercased()) }
        for (pattern, name) in names { out = Rewrite.sub(#"(?<!/)\b(?:"# + pattern + #")\b(?!/)"#, NSRegularExpression.escapedTemplate(for: name), out) }
        return bareName(SpokenCode.join(out))
    }

    private static func cased(_ words: String, _ style: String) -> String {
        let w = words.lowercased().split(separator: " ").map(String.init)
        switch style {
        case "snake": return w.joined(separator: "_")
        case "kebab": return w.joined(separator: "-")
        case "pascal": return w.map(\.capitalized).joined()
        default: return w[0] + w.dropFirst().map(\.capitalized).joined()
        }
    }

    /// A file name, address or path said alone is not a sentence: no capital, no full stop.
    private static func bareName(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.contains(" "), Rewrite.matches(#"^(?:[~.]{0,2}/)?[\w./@:~+-]+$"#, t),
              Rewrite.matches(#"[\w]\.(?:"# + ext + "|" + tld + #")[.]?$|^(?:https?:|localhost|[~.]{0,2}/|--?\w|\.\w)|\w/\w|\w@\w|_"#, t) else { return text }
        let name = t.hasSuffix(".") && !t.hasSuffix("..") ? String(t.dropLast()) : t
        let rest = name.dropFirst().prefix { $0 != "." && $0 != "/" }
        return rest.contains(where: \.isUppercase) || ["readme", "dockerfile", "makefile", "license"].contains(where: { name.lowercased().hasPrefix($0) }) ? name : name.prefix(1).lowercased() + name.dropFirst()
    }

    private static let commands = "git|docker|npm|npx|yarn|pnpm|pip|brew|curl|grep|ls|rm|cp|mv|cd|chmod|sudo|kubectl|python|node|cargo|swift|tar|ssh|make|terraform|aws|gcloud"

    /// Flags and folders said to a terminal: "git commit dash m", "dash dash no dash cache", "cd dot dot".
    private static func commandLine(_ text: String) -> String {
        guard Rewrite.matches(#"\b(?:dash|tilde|dot|[a-z]+-[a-z]{1,2})\b"#, text) else { return text }
        var out = Rewrite.sub(#"(^|\s)(?:dash dash|double dash)\s+([a-z0-9]+(?:\s+dash\s+[a-z0-9]{2,})*)\b"#, text) { $0[1] + "--" + joined($0[2]).lowercased() }
        out = Rewrite.sub(#"\btilde\s+slash\s+"#, "~/", out)
        out = Rewrite.sub(#"(?<!\bdot)(^|\s)dot slash\s+(?=[a-z0-9])"#, out) { $0[1] + "./" }
        guard Rewrite.matches(#"\b(?:"# + commands + #"|c d)\b"#, out) else { return out }
        out = Rewrite.sub(#"\bc ?d\s+dot dot\b(?!\s+slash)[.]?"#, out) { _ in "cd \u{4}\u{4}" }
        out = Rewrite.sub(#"\b(git add) dot(?=[.,]?$|\s+(?:and|then)\b)[.]?"#, out) { $0[1].lowercased() + " \u{4}" }
        // One to three letters after "dash", behind a command in the same sentence.
        out = Rewrite.sub(#"\b((?:"# + commands + #")\b[^.!?]*?)\s+dash\s+([a-z]{1,2})\b(?!')"#, out) { flag($0) }
        out = Rewrite.sub(#"\b((?:"# + commands + #")\b[^.!?]*?)\s+dash\s+([a-z]{1,2})\b(?!')"#, out) { flag($0) }
        out = Rewrite.sub(#"\b(rm|commit|checkout|ls|curl|grep)-([a-z]{1,2})\b"#, out) { $0[1] + " -" + ($0[1].lowercased() == "curl" ? $0[2].uppercased() : $0[2].lowercased()) }
        return Rewrite.sub(#"\bch[ie]?mod ?(\d{3,4})\b"#, "chmod $1", out)
    }

    private static func flag(_ m: [String]) -> String {
        m[1] + " -" + (Rewrite.matches(#"\bcurl\b"#, m[1]) && m[2].count == 1 && "xhd".contains(m[2].lowercased()) && m[2].lowercased() != "d" ? m[2].uppercased() : m[2].lowercased())
    }

    private static let notLocal: Set<String> = ["it", "me", "us", "them", "him", "her", "this", "that", "pricing", "look", "page", "site", "docs", "available", "live", "back", "available", "up", "one", "everything", "something", "account", "online", "everyone", "everybody", "someone", "somebody", "anyone", "people", "folks", "staff", "customers", "users", "colleagues", "all", "us", "here", "there", "anywhere"]

    private static func joined(_ s: String) -> String {
        var out = s
        for (word, mark) in [("dot", "."), ("underscore", "_"), ("dash", "-"), ("hyphen", "-"), ("plus", "+")] {
            out = out.replacingOccurrences(of: #"\s+"# + word + #"\s+"#, with: mark, options: [.regularExpression, .caseInsensitive])
        }
        return out
    }

    private static func slashed(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*(?:forward\s+)?(?:slash|/)\s*"#, with: "/", options: [.regularExpression, .caseInsensitive])
    }

    /// Only pairs that are hardly ever meant as two ordinary words.
    private static let names: [(String, String)] = [
        (#"fast ?api"#, "FastAPI"), (#"web socket"#, "WebSocket"), (#"web sockets"#, "WebSockets"), (#"type script(?! (?:pages?|on|in|by|lines)\b)"#, "TypeScript"),
        (#"java script"#, "JavaScript"), (#"docker ?file"#, "Dockerfile"), (#"docker compose"#, "Docker Compose"), (#"(?:git|get) hub(?! ?caps?\b)"#, "GitHub"), (#"git lab"#, "GitLab"),
        (#"post ?gres|postgas"#, "Postgres"), (#"date ?fns|date f\.?n\.?s"#, "date-fns"), (#"vyte"#, "Vite"), (#"post ?gre ?sql|post ?gres ?q ?l"#, "PostgreSQL"), (#"my sequel|(?<=\b(?:to|from|in|use|using|on|and) )my SQL(?= (?:to|database|server|table|and|over)\b)"#, "MySQL"), (#"reddis"#, "Redis"), (#"es lint|slint(?= (?:config|rules?|errors?|warnings?|plugin)\b)"#, "ESLint"), (#"versel|versal(?! studios?\b)|ver cell"#, "Vercel"), (#"cooper ?net(?:ties|es|ies)"#, "Kubernetes"), (#"data ?dog"#, "Datadog"),
        (#"graph ?q ?l"#, "GraphQL"), (#"jason(?= (?:file|object|payload|response|schema|body|blob|parser|string|field|format|array|output)s?\b)|(?<=\b(?:returns|valid|parse|parses|nested|raw) )jason(?!')"#, "JSON"), (#"next ?js|next dot js|next j's"#, "Next.js"), (#"node ?js|node dot js"#, "Node.js"), (#"open ai"#, "OpenAI"),
        (#"chat ?g ?p ?t"#, "ChatGPT"), (#"kuber ?net(?:es|ies)"#, "Kubernetes"), (#"mongo ?d ?b"#, "MongoDB"), (#"dynamo ?d ?b"#, "DynamoDB"),
        (#"red is (?=cache|cluster|instance|server)"#, "Redis "), (#"tail ?wind css"#, "Tailwind CSS"), (#"supa ?base|super ?base"#, "Supabase"), (#"fire ?base"#, "Firebase"),
        (#"pie torch|py torch"#, "PyTorch"), (#"num pie|num py"#, "NumPy"), (#"py test"#, "pytest"), (#"pi ?dantic|pie dantic"#, "Pydantic"),
        (#"terra form"#, "Terraform"), (#"web ?hook"#, "webhook"), (#"web ?hooks"#, "webhooks"), (#"vs code"#, "VS Code"), (#"x code"#, "Xcode"),
        (#"(?:dot )?(?:get|git) ignore"#, ".gitignore"), (#"get rebase"#, "git rebase"), (#"get stash"#, "git stash"),
    ]

    private static let trigger: String = #"\b(?:dot|colon|slash|underscore|dash|(?:camel|pascal|snake|kebab) case|(?:rm|commit|checkout|ls|curl|grep)-[a-z]{1,2}|ch[ie]?mod ?\d+|[45]\.0\d|megs|megabytes|mega bytes|gigs|gigabytes|giga bytes)\b|\sat\s+[a-z0-9.-]+\.(?:"# + tld + #")\b|\b(?:"# + names.map(\.0).joined(separator: "|") + #")\b"#
}

/// Regular expressions, compiled once.
enum Rewrite {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var compiled: [String: NSRegularExpression] = [:]

    static func regex(_ pattern: String) -> NSRegularExpression {
        lock.lock()
        defer { lock.unlock() }
        if let known = compiled[pattern] { return known }
        let new = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        compiled[pattern] = new
        return new
    }

    static func matches(_ pattern: String, _ text: String) -> Bool {
        regex(pattern).firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    static func sub(_ pattern: String, _ template: String, _ text: String) -> String {
        regex(pattern).stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }

    /// `replace` gets the whole match and then its groups ("" for one that is absent).
    static func sub(_ pattern: String, _ text: String, _ replace: ([String]) -> String) -> String {
        let ns = text as NSString
        var out = "", last = 0
        for m in regex(pattern).matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += replace((0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) })
            last = m.range.upperBound
        }
        return out + ns.substring(from: last)
    }
}
