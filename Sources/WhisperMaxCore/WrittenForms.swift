import Foundation

/// Part of "Clean up what I say": writes out things that were spelled aloud ("ops at northwind dot
/// io", "config dot yaml", "512 megs") and software names the speech model splits ("fast API").
/// Each rule needs a sign that the word was not meant literally, such as a real domain ending.
enum WrittenForms {
    private static let tld = "com|org|net|io|ai|dev|app|co|edu|gov|us|uk|ca|me|xyz|so|sh|tech|info|biz|health"
    private static let ext = "py|ts|tsx|js|jsx|mjs|json|yaml|yml|toml|md|txt|csv|tsv|sql|html|css|scss|swift|go|rs|rb|java|kt|cpp|php|sh|env|lock|log|pdf|docx|xlsx|pptx|png|jpg|jpeg|svg|gif|mp4|mp3|wav|zip|gitignore|dockerignore|bashrc|zshrc|xml|ini|conf|cfg|ipynb|plist"
    private static let role = "ops|support|info|hello|hi|sales|billing|admin|team|press|jobs|careers|help|contact|hr|legal|security|accounts|accounting|orders|office|events|feedback|marketing|finance|payroll|noreply|no-reply|returns|service|frontdesk|reception|bookings|reservations|rentals|leasing|membership|donations|volunteer|invoices"

    static func write(_ text: String) -> String {
        guard Rewrite.matches(trigger, text) else { return text }
        var out = text
        // "example dot com", "jane dot doe at": first the domain, then what stands before it.
        out = Rewrite.sub(#"\b([a-z0-9-]+)\s+dot\s+(?=(?:[a-z0-9-]+\s+dot\s+)?(?:"# + tld + #")\b)"#, "$1.", out)
        let domain = #"((?:[a-z0-9-]+\.)+(?:"# + tld + #"))\b"#
        // jane dot doe at example.com; jane underscore doe at example.com
        out = Rewrite.sub(#"\b([a-z0-9]+(?:(?:\s+(?:dot|underscore|dash|hyphen|plus)\s+|[._-])[a-z0-9]+)+)\s+at\s+"# + domain, out) {
            joined($0[1]).lowercased() + "@" + $0[2].lowercased()
        }
        out = Rewrite.sub(#"\b("# + role + #"|[a-z]+\d+)\s+at\s+"# + domain, out) { $0[1].lowercased() + "@" + $0[2].lowercased() }
        // One plain word needs a lead-in: "email me at sam at example.com", "send it to dana at example.com".
        out = Rewrite.sub(#"\b((?:e-?mail(?: address)?(?: is|:)?|(?:me|us|him|her|them|out) at|(?:send|sent|forward|forwarded|email|emailed|write|copy|cc|reply)(?: \w+){0,5}? to|cc|address is|it's|contact|ping)\s+)([a-z]+)\s+at\s+"# + domain, out) {
            notLocal.contains($0[2].lowercased()) ? $0[0] : $0[1] + $0[2].lowercased() + "@" + $0[3].lowercased()
        }
        // acme.com slash pricing slash teams
        out = Rewrite.sub(#"\b"# + domain + #"((?:\s*(?:forward\s+)?(?:slash|/)\s*[a-z0-9][a-z0-9-]*(?:\s+dash\s+[a-z0-9]+)*)+)"#, out) {
            $0[1].lowercased() + joined(slashed($0[2])).lowercased()
        }
        out = Rewrite.sub(#"\b([a-z0-9]+(?:\s+dash\s+[a-z0-9]+)+)(?=\s+dot\s+(?:"# + ext + #")\b)"#, out) { joined($0[1]).lowercased() }
        out = Rewrite.sub(#"\blocalhost\s+colon\s+(\d+)((?:\s+slash\s+[a-z0-9_-]+)*)"#, out) { "localhost:" + $0[1] + slashed($0[2]).lowercased() }
        out = Rewrite.sub(#"\bslash\s+((?:var|etc|usr|tmp|home|opt|users|api|dev|bin)(?:\s+slash\s+[a-z0-9_.-]+)*)"#, out) { "/" + slashed($0[1]).lowercased() }
        // cd dot dot slash source
        out = Rewrite.sub(#"\b(?:dot dot slash\s+)+"#, out) { String(repeating: "../", count: $0[0].components(separatedBy: "slash").count - 1) }
        // src slash components slash button
        out = Rewrite.sub(#"\b(source|src|app|api|lib|docs|etc|usr|var|tmp|bin|packages|tests?|components|utils|services|public|assets|scripts|config)((?:\s+slash\s+[a-z0-9_.-]+)+)"#, out) {
            $0[1].lowercased() + slashed($0[2])
        }
        out = Rewrite.sub(#"\b([a-z0-9]+)\s+underscore\s+([a-z0-9]+)\b"#, out) { ($0[1] + "_" + $0[2]).lowercased() }
        // config dot yaml, dot env
        out = Rewrite.sub(#"\b([a-z0-9_-]+(?:\.[a-z0-9_-]+)*)\s+dot\s+("# + ext + #")\b"#, out) {
            let name = $0[1], kind = $0[2].lowercased()
            if ["the", "a", "an", "add", "open", "edit", "with", "from", "is", "for", "called", "named", "your", "my", "our", "in", "to", "and", "of", "or"].contains(name.lowercased()) { return name + " ." + kind }
            let plain = name.dropFirst().allSatisfy { !$0.isUppercase }
            return (plain && name.lowercased() != "readme" ? name.lowercased() : name) + "." + kind
        }
        out = Rewrite.sub(#"\b(\d+(?:\.\d+)?)\s+(?:megs|mega ?bytes)\b"#, "$1 MB", out)
        out = Rewrite.sub(#"\b(\d+(?:\.\d+)?)\s+(?:gigs|giga ?bytes)\b"#, "$1 GB", out)
        for (pattern, name) in names { out = Rewrite.sub(#"\b"# + pattern + #"\b"#, NSRegularExpression.escapedTemplate(for: name), out) }
        return out
    }

    private static let notLocal: Set<String> = ["it", "me", "us", "them", "him", "her", "this", "that", "pricing", "look", "page", "site", "docs", "available", "live", "back", "available", "up", "one", "everything", "something", "account", "online"]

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
        (#"post ?gres"#, "Postgres"), (#"post ?gre ?sql|post ?gres ?q ?l"#, "PostgreSQL"), (#"my sequel|(?<=\b(?:to|from|in|use|using|on|and) )my SQL(?= (?:to|database|server|table|and|over)\b)"#, "MySQL"), (#"reddis"#, "Redis"), (#"es lint"#, "ESLint"), (#"versel|ver cell"#, "Vercel"), (#"cooper ?net(?:ties|es|ies)"#, "Kubernetes"), (#"data ?dog"#, "Datadog"),
        (#"graph ?q ?l"#, "GraphQL"), (#"jason(?= (?:file|object|payload|response|schema|body|blob|parser|string|field|format|array|output)s?\b)|(?<=\b(?:returns|valid|parse|parses|nested|raw) )jason(?!')"#, "JSON"), (#"next ?js|next dot js"#, "Next.js"), (#"node ?js|node dot js"#, "Node.js"), (#"open ai"#, "OpenAI"),
        (#"chat ?g ?p ?t"#, "ChatGPT"), (#"kuber ?net(?:es|ies)"#, "Kubernetes"), (#"mongo ?d ?b"#, "MongoDB"), (#"dynamo ?d ?b"#, "DynamoDB"),
        (#"red is (?=cache|cluster|instance|server)"#, "Redis "), (#"tail ?wind css"#, "Tailwind CSS"), (#"supa ?base"#, "Supabase"), (#"fire ?base"#, "Firebase"),
        (#"pie torch|py torch"#, "PyTorch"), (#"num pie|num py"#, "NumPy"), (#"py test"#, "pytest"), (#"pi ?dantic|pie dantic"#, "Pydantic"),
        (#"terra form"#, "Terraform"), (#"web ?hook"#, "webhook"), (#"web ?hooks"#, "webhooks"), (#"vs code"#, "VS Code"), (#"x code"#, "Xcode"),
        (#"get ignore|git ignore"#, ".gitignore"), (#"get rebase"#, "git rebase"), (#"get stash"#, "git stash"),
    ]

    private static let trigger: String = #"\b(?:dot|colon|slash|underscore|megs|megabytes|mega bytes|gigs|gigabytes|giga bytes)\b|\sat\s+[a-z0-9.-]+\.(?:"# + tld + #")\b|\b(?:"# + names.map(\.0).joined(separator: "|") + #")\b"#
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
