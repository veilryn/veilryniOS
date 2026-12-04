import Foundation

// Turns parsed filters into WebKit content-rule lists (WKContentRuleList
// JSON: trigger + action). Written for Veilryn.
//
// WebKit's rules differ from uBO's matching in ways this file works around:
//  - `ignore-previous-rules` only cancels rules earlier in the same list, so
//    every network chunk repeats all exceptions after its own blocks, and
//    `$important` blocks come after the exceptions.
//  - url-filter is a small regex dialect: no `|`, no `{n}`, no `\d`/`\w`,
//    no lookaround. ABP patterns are converted; regex filters are rewritten
//    where possible and skipped otherwise.
//  - Cosmetic rules live in their own list, so a `$generichide` exception
//    (ignore-previous-rules) can't cancel network blocking.

struct CompiledRules: Sendable {
    /// Network rule lists, each under WebKit's size limit, as JSON text.
    var networkChunks: [String] = []
    /// The cosmetic (element hiding) rule list, as JSON text.
    var cosmetic: String = "[]"
    /// Selectors that went into `css-display-none` rules (validated by WebKit before compiling).
    var stats = Stats()

    struct Stats: Sendable, Codable, Equatable {
        var networkRules = 0
        var cosmeticRules = 0
        var genericSelectors = 0
        var specificSelectors = 0
        var procedural = 0
        var scriptlets = 0
        var unsupported = 0
        var unsupportedReasons: [String: Int] = [:]
    }
}

enum ContentRuleCompiler {
    /// Rules per network list. WebKit accepts up to 150,000; smaller lists
    /// compile faster and fail more cheaply.
    static let chunkSize = 50_000
    /// Selectors per generic hiding rule.
    static let selectorsPerRule = 250

    typealias Rule = [String: Any]

    /// - Parameter invalidSelectors: selectors WebKit rejected (see ContentBlocker).
    static func compile(_ parsed: ParsedFilters, invalidSelectors: Set<String> = []) -> CompiledRules {
        var out = CompiledRules()
        var stats = CompiledRules.Stats()
        var reasons = parsed.unsupported

        // MARK: Network
        var blocks: [Rule] = []
        var importantBlocks: [Rule] = []
        var exceptions: [Rule] = []
        var documentExceptions: [Rule] = []
        var cosmeticPageExceptions: [(rule: Rule, generic: Bool)] = []

        for f in parsed.network {
            if f.removeparam != nil { continue }  // applied to page loads by the navigation handler
            if f.generichide || f.elemhide || f.specifichide {
                // Page-level cosmetic exceptions go to the cosmetic list.
                guard var trigger = pageTrigger(for: f) else { reasons["Unsupported page exception", default: 0] += 1; continue }
                trigger["url-filter"] = ".*"
                cosmeticPageExceptions.append(([ "trigger": trigger, "action": ["type": "ignore-previous-rules"] ],
                                               f.generichide && !f.elemhide))
                continue
            }
            let isDocumentException = f.isException && f.types == ["document"]
            if isDocumentException {
                // @@||site^$document: no filtering at all on that page.
                guard var trigger = pageTrigger(for: f) else { reasons["Unsupported page exception", default: 0] += 1; continue }
                trigger["url-filter"] = ".*"
                documentExceptions.append(["trigger": trigger, "action": ["type": "ignore-previous-rules"]])
                continue
            }
            let triggers: [Rule]
            switch triggersFor(f) {
            case .success(let t): triggers = t
            case .failure(let reason):
                reasons[reason.message, default: 0] += 1
                continue
            }
            for trigger in triggers {
                let rule: Rule = ["trigger": trigger, "action": ["type": f.isException ? "ignore-previous-rules" : "block"]]
                if f.isException { exceptions.append(rule) } else if f.important { importantBlocks.append(rule) } else { blocks.append(rule) }
            }
        }

        let tail = exceptions + importantBlocks + documentExceptions
        let room = max(chunkSize - tail.count, 10_000)
        var index = 0
        repeat {
            let slice = Array(blocks[index..<min(index + room, blocks.count)])
            out.networkChunks.append(json(slice + tail))
            stats.networkRules += slice.count + tail.count
            index += room
        } while index < blocks.count

        // MARK: Cosmetic
        // Generic selectors (no hostnames), minus those excepted everywhere.
        var genericSelectors: [String] = []
        var genericSeen = Set<String>()
        var genericExceptHosts: [String: [String]] = [:]   // selector -> hosts where it's excepted
        var specific: [String: [String]] = [:]             // selector -> hosts
        var specificExclude: [String: [String]] = [:]       // selector -> hosts (from ~host or #@#)
        var removedEverywhere = Set<String>()

        for c in parsed.cosmetic {
            switch c.kind {
            case .procedural: stats.procedural += 1; continue
            case .scriptlet: stats.scriptlets += 1; continue
            case .html: reasons["HTML filter (##^)", default: 0] += 1; continue
            case .hide: break
            }
            let selector = c.body
            if invalidSelectors.contains(selector) { reasons["Selector WebKit can't use", default: 0] += 1; continue }
            if c.isException {
                if c.includeHosts.isEmpty { removedEverywhere.insert(selector) } else {
                    genericExceptHosts[selector, default: []].append(contentsOf: c.includeHosts)
                    specificExclude[selector, default: []].append(contentsOf: c.includeHosts)
                }
                continue
            }
            if c.includeHosts.isEmpty {
                if genericSeen.insert(selector).inserted { genericSelectors.append(selector) }
                // "~host##sel": generic but not on host.
                if !c.excludeHosts.isEmpty { genericExceptHosts[selector, default: []].append(contentsOf: c.excludeHosts) }
            } else {
                specific[selector, default: []].append(contentsOf: c.includeHosts)
                if !c.excludeHosts.isEmpty { specificExclude[selector, default: []].append(contentsOf: c.excludeHosts) }
            }
        }

        var cosmeticRules: [Rule] = []
        // 1. Generic hiding, batched; selectors with host exceptions get their own rule.
        var batch: [String] = []
        func flush() {
            guard !batch.isEmpty else { return }
            cosmeticRules.append(hideRule(batch, trigger: ["url-filter": ".*"]))
            batch.removeAll(keepingCapacity: true)
        }
        for selector in genericSelectors where !removedEverywhere.contains(selector) {
            stats.genericSelectors += 1
            if let hosts = genericExceptHosts[selector] {
                cosmeticRules.append(hideRule([selector], trigger: ["url-filter": ".*", "unless-domain": domainList(hosts)]))
            } else {
                batch.append(selector)
                if batch.count == selectorsPerRule { flush() }
            }
        }
        flush()
        // 2. $generichide exceptions cancel only the generic rules above.
        cosmeticRules += cosmeticPageExceptions.filter(\.generic).map(\.rule)
        // 3. Site-specific hiding, grouped by identical host sets.
        var byHosts: [[String]: [String]] = [:]
        for (selector, hosts) in specific where !removedEverywhere.contains(selector) {
            let excluded = Set(specificExclude[selector] ?? [])
            let kept = Array(Set(hosts).subtracting(excluded)).sorted()
            guard !kept.isEmpty else { continue }
            byHosts[kept, default: []].append(selector)
            stats.specificSelectors += 1
        }
        for (hosts, selectors) in byHosts.sorted(by: { $0.key.joined() < $1.key.joined() }) {
            guard let trigger = hostTrigger(hosts) else { reasons["Unsupported hostname", default: 0] += selectors.count; continue }
            for start in stride(from: 0, to: selectors.count, by: selectorsPerRule) {
                cosmeticRules.append(hideRule(Array(selectors[start..<min(start + selectorsPerRule, selectors.count)]), trigger: trigger))
            }
        }
        // 4. $elemhide / $document exceptions cancel all cosmetic filtering.
        cosmeticRules += cosmeticPageExceptions.filter { !$0.generic }.map(\.rule)
        cosmeticRules += documentExceptions
        out.cosmetic = json(cosmeticRules)
        stats.cosmeticRules = cosmeticRules.count

        stats.unsupportedReasons = reasons
        stats.unsupported = reasons.values.reduce(0, +)
        out.stats = stats
        return out
    }

    // MARK: Triggers

    struct Unsupported: Error { let message: String }

    /// One filter can need more than one WebKit rule (a trailing `^` that
    /// may also mean "end of address", or a regex with top-level `|`).
    static func triggersFor(_ f: NetworkFilter) -> Result<[Rule], Unsupported> {
        var base: Rule = [:]
        // Resource types
        let isHostnameOnly: Bool = { if case .hostname = f.pattern { return true }; return false }()
        if !f.types.isEmpty {
            var types = Set<String>()
            for t in f.types {
                switch t {
                case "script": types.insert("script")
                case "image": types.insert("image")
                case "stylesheet": types.insert("style-sheet")
                case "font": types.insert("font")
                case "media": types.insert("media")
                case "subdocument": types.insert("document")
                case "document": types.insert("document")
                case "popup": types.insert("popup")
                case "ping": types.insert("ping")
                case "xmlhttprequest", "websocket", "other", "object": types.insert("raw")
                default: break
                }
            }
            guard !types.isEmpty else { return .failure(Unsupported(message: "No resource type WebKit knows")) }
            base["resource-type"] = types.sorted()
            if f.types.contains("subdocument") && !f.types.contains("document") {
                // Frames only, never the page itself.
                if types == ["document"] { base["load-context"] = ["child-frame"] }
            } else if f.types == ["document"] {
                base["load-context"] = ["top-frame"]
            }
        } else if !isHostnameOnly || f.isException {
            // uBO: without a type, a filter applies to every resource but the page itself and pop-ups.
            // Hostname-only blocks also block the page (uBO's strict blocking).
            base["resource-type"] = ["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "ping"]
        }
        switch f.party {
        case .any: break
        case .first: base["load-type"] = ["first-party"]
        case .third: base["load-type"] = ["third-party"]
        }
        if f.matchCase { base["url-filter-is-case-sensitive"] = true }

        // Domains: if-domain / unless-domain can't be combined; entities (google.*) need if-top-url.
        if !f.includeDomains.isEmpty || !f.excludeDomains.isEmpty {
            let hasEntity = (f.includeDomains + f.excludeDomains).contains { $0.hasSuffix(".*") }
            if hasEntity {
                if !f.includeDomains.isEmpty { base["if-top-url"] = f.includeDomains.map(topURLPattern) }
                else { base["unless-top-url"] = f.excludeDomains.map(topURLPattern) }
            } else if !f.includeDomains.isEmpty {
                // Negations inside a positive set (a.com|~sub.a.com) are dropped: WebKit has no way to say both.
                base["if-domain"] = domainList(f.includeDomains)
            } else {
                base["unless-domain"] = domainList(f.excludeDomains)
            }
        }

        var filters: [String]
        switch f.pattern {
        case .any where !f.toHosts.isEmpty:
            filters = f.toHosts.map(topURLPattern)
        case .any:
            filters = [".*"]
        case .hostname(let host):
            filters = ["^[^:]+://+([^:/]+\\.)?" + escape(host) + "[:/]"]
        case .plain(let p):
            guard let converted = convertPlain(p) else { return .failure(Unsupported(message: "Pattern WebKit can't express")) }
            filters = converted
        case .regex(let r):
            guard let converted = convertRegex(r) else { return .failure(Unsupported(message: "Regular expression WebKit can't express")) }
            filters = converted
        }
        return .success(filters.map { var t = base; t["url-filter"] = $0; return t })
    }

    /// For page-level exceptions (`$document`, `$generichide`...): which pages.
    static func pageTrigger(for f: NetworkFilter) -> Rule? {
        switch f.pattern {
        case .hostname(let host):
            return ["if-domain": domainList([host])]
        case .any:
            guard !f.includeDomains.isEmpty else { return nil }
            return f.includeDomains.contains { $0.hasSuffix(".*") }
                ? ["if-top-url": f.includeDomains.map(topURLPattern)]
                : ["if-domain": domainList(f.includeDomains)]
        case .plain(let p):
            guard let regexes = convertPlain(p) else { return nil }
            return ["if-top-url": regexes]
        case .regex(let r):
            guard let regexes = convertRegex(r) else { return nil }
            return ["if-top-url": regexes]
        }
    }

    static func hostTrigger(_ hosts: [String]) -> Rule? {
        if hosts.contains(where: { $0.hasSuffix(".*") }) {
            return ["url-filter": ".*", "if-top-url": hosts.map(topURLPattern)]
        }
        return ["url-filter": ".*", "if-domain": domainList(hosts)]
    }

    /// "*example.com" matches the domain and its subdomains, like uBO.
    static func domainList(_ hosts: [String]) -> [String] {
        Array(Set(hosts.map { "*" + $0 })).sorted()
    }

    /// `google.*` -> any public suffix after "google.".
    static func topURLPattern(_ host: String) -> String {
        if host.hasSuffix(".*") {
            return "^[^:]+://+([^:/]+\\.)?" + escape(String(host.dropLast(2))) + "\\.[^:/]+[:/]"
        }
        return "^[^:]+://+([^:/]+\\.)?" + escape(host) + "[:/]"
    }

    static func hideRule(_ selectors: [String], trigger: Rule) -> Rule {
        ["trigger": trigger, "action": ["type": "css-display-none", "selector": selectors.joined(separator: ", ")]]
    }

    // MARK: Pattern conversion

    static let regexSpecials: Set<Character> = [".", "+", "?", "(", ")", "[", "]", "\\", "$", "^", "{", "}", "|", "*", "/"]

    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count + 4)
        for c in s {
            if c == "/" { out.append("/"); continue }
            if regexSpecials.contains(c) { out.append("\\") }
            out.append(c)
        }
        return out
    }

    /// The `^` separator: anything but a letter, digit or `_-.%`.
    static let separator = "[^a-zA-Z0-9_.%-]"

    /// ABP pattern -> url-filter regexes. Nil if WebKit can't express it.
    static func convertPlain(_ pattern: String) -> [String]? {
        var p = Substring(pattern)
        var prefix = ""
        var hostAnchored = false
        if p.hasPrefix("||") {
            prefix = "^[^:]+://+([^:/]+\\.)?"
            hostAnchored = true
            p = p.dropFirst(2)
        } else if p.hasPrefix("|") {
            prefix = "^"
            p = p.dropFirst()
        }
        var anchoredEnd = false
        if p.hasSuffix("|") {
            anchoredEnd = true
            p = p.dropLast()
        }
        guard !p.contains("{") && !p.contains("}") else { return nil }

        var body = ""
        var inHost = hostAnchored
        var trailingSeparator = false
        let chars = Array(p)
        for (i, c) in chars.enumerated() {
            switch c {
            case "*":
                body += ".*"
                inHost = false
            case "^":
                if i == chars.count - 1 && !anchoredEnd {
                    trailingSeparator = true
                } else {
                    body += inHost ? "[:/?]" : separator
                }
                inHost = false
            default:
                if inHost && (c == "/" || c == ":" || c == "?") { inHost = false }
                if regexSpecials.contains(c) && c != "/" { body.append("\\") }
                body.append(c)
            }
        }
        if body.hasPrefix(".*") && prefix.isEmpty { body.removeFirst(2) }
        while body.hasSuffix(".*") && !anchoredEnd { body.removeLast(2) }
        let end = anchoredEnd ? "$" : ""
        if trailingSeparator {
            // "^" at the end: a separator character, or the end of the address.
            if inHost { return [prefix + body + "[:/?]"] }
            return [prefix + body + separator + end, prefix + body + "$"]
        }
        let result = prefix + body + end
        return result.isEmpty ? nil : [result]
    }

    /// Rewrites a JavaScript regex into WebKit's url-filter dialect:
    /// top-level `|` becomes several rules, `\d \w` become classes, `{n,m}`
    /// is expanded when small. Anything else unsupported returns nil.
    static func convertRegex(_ regex: String) -> [String]? {
        // Non-capturing groups are fine as plain groups.
        var r = regex.replacingOccurrences(of: "(?:", with: "(")
        if r.contains("(?") || r.contains("\\b") || r.contains("\\B") || r.contains("\\s") || r.contains("\\S") { return nil }
        r = r.replacingOccurrences(of: "\\d", with: "[0-9]")
            .replacingOccurrences(of: "\\w", with: "[a-zA-Z0-9_]")
            .replacingOccurrences(of: "\\D", with: "[^0-9]")
            .replacingOccurrences(of: "\\W", with: "[^a-zA-Z0-9_]")
        guard let alternatives = splitTopLevel(r) else { return nil }
        var out: [String] = []
        for alt in alternatives {
            guard let expanded = expandRepetitions(alt), isWebKitRegex(expanded) else { return nil }
            out.append(expanded)
        }
        return out.isEmpty ? nil : out
    }

    /// Splits on `|` outside groups and classes. Nil if `|` appears inside a group.
    static func splitTopLevel(_ r: String) -> [String]? {
        var parts: [String] = []
        var current = ""
        var depth = 0
        var inClass = false
        var escaped = false
        for c in r {
            if escaped { current.append(c); escaped = false; continue }
            switch c {
            case "\\": escaped = true; current.append(c)
            case "[": inClass = true; current.append(c)
            case "]": inClass = false; current.append(c)
            case "(" where !inClass: depth += 1; current.append(c)
            case ")" where !inClass: depth -= 1; current.append(c)
            case "|" where !inClass:
                if depth > 0 { return nil }
                parts.append(current); current = ""
            default: current.append(c)
            }
        }
        parts.append(current)
        return parts.filter { !$0.isEmpty }
    }

    /// `x{3}` -> `xxx`, `x{2,4}` -> `xxx?x?`, `x{2,}` -> `xxx*`, for small
    /// counts on a single atom (a character, an escape, a class or a group).
    static func expandRepetitions(_ r: String) -> String? {
        guard r.contains("{") else { return r }
        var out: [Character] = []
        var atomStart = 0
        var groupStarts: [Int] = []
        let chars = Array(r)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "\\":
                guard i + 1 < chars.count else { return nil }
                atomStart = out.count
                out.append(c); out.append(chars[i + 1]); i += 2
                continue
            case "[":
                atomStart = out.count
                var j = i + 1
                if j < chars.count && chars[j] == "]" { j += 1 }
                while j < chars.count && chars[j] != "]" { if chars[j] == "\\" { j += 1 }; j += 1 }
                guard j < chars.count else { return nil }
                out.append(contentsOf: chars[i...j]); i = j + 1
                continue
            case "(":
                groupStarts.append(out.count)
                out.append(c)
            case ")":
                guard let start = groupStarts.popLast() else { return nil }
                out.append(c)
                atomStart = start
            case "{":
                guard let close = chars[i...].firstIndex(of: "}") else { return nil }
                let nums = String(chars[(i + 1)..<close]).split(separator: ",", omittingEmptySubsequences: false)
                guard let lo = Int(nums[0]), nums.count <= 2 else { return nil }
                let hi: Int? = nums.count == 1 ? lo : (nums[1].isEmpty ? nil : Int(nums[1]))
                if nums.count == 2 && !nums[1].isEmpty && hi == nil { return nil }
                guard lo <= 16, (hi ?? lo) <= 16, (hi ?? lo) >= lo, atomStart < out.count else { return nil }
                let atom = Array(out[atomStart...])
                out.removeSubrange(atomStart...)
                for _ in 0..<lo { out.append(contentsOf: atom) }
                if let hi {
                    for _ in 0..<(hi - lo) { out.append(contentsOf: atom); out.append("?") }
                } else {
                    out.append(contentsOf: atom); out.append("*")
                }
                i = close + 1
                continue
            case "*", "+", "?":
                out.append(c)
            default:
                atomStart = out.count
                out.append(c)
            }
            i += 1
        }
        return String(out)
    }

    /// WebKit's url-filter: ASCII, `.`, classes, groups, `* + ?`, `^` first, `$` last.
    static func isWebKitRegex(_ r: String) -> Bool {
        guard !r.isEmpty, r.allSatisfy(\.isASCII) else { return false }
        let chars = Array(r)
        var escaped = false
        var inClass = false
        for (i, c) in chars.enumerated() {
            if escaped {
                // Escaped letters are character-class shortcuts WebKit lacks.
                if c.isLetter { return false }
                escaped = false; continue
            }
            switch c {
            case "\\": escaped = true
            case "[": inClass = true
            case "]": inClass = false
            case "|", "{", "}": if !inClass { return false }
            case "^": if !inClass && i != 0 { return false }
            case "$": if !inClass && i != chars.count - 1 { return false }
            default: break
            }
        }
        return !escaped
    }

    // MARK: JSON

    static func json(_ rules: [Rule]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.withoutEscapingSlashes]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
