import Foundation

// Scriptlets and procedural cosmetic filters, indexed by hostname, so each
// page load gets only the filters for its own site. Built off the main
// thread after the lists are parsed, saved next to the lists, and queried
// before every page load (ContentBlocker.prepare).

struct InjectionIndex: Codable, Sendable {
    struct Entry: Codable, Sendable {
        enum Kind: String, Codable, Sendable { case scriptlet, procedural, html }
        var kind: Kind
        /// Scriptlet call ("name, args") or selector.
        var body: String
        var hosts: [String]
        var notHosts: [String]
        var trusted: Bool
    }

    /// Why a page gets no scriptlets or cosmetic filters at all.
    struct PageException: OptionSet, Codable, Sendable {
        let rawValue: Int
        /// $generichide: no generic cosmetic filters.
        static let generic = PageException(rawValue: 1)
        /// $specifichide: no site-specific cosmetic filters or scriptlets.
        static let specific = PageException(rawValue: 2)
        /// $document / $elemhide: nothing.
        static let all: PageException = [.generic, .specific]
    }

    var entries: [Entry] = []
    /// hostname or entity ("google.*") -> entry indexes
    var byHost: [String: [Int]] = [:]
    /// Entries without hostnames (generic).
    var generic: [Int] = []
    /// hostname -> bodies excepted there ("" = every scriptlet).
    var exceptions: [String: [String]] = [:]
    /// Bodies excepted everywhere.
    var globalExceptions: Set<String> = []
    var pageExceptions: [String: Int] = [:]

    var scriptletCount = 0
    var proceduralCount = 0
    var missingScriptlets: [String: Int] = [:]

    // MARK: Building

    static func build(from parsed: ParsedFilters) -> InjectionIndex {
        var index = InjectionIndex()
        for c in parsed.cosmetic {
            let kind: Entry.Kind
            switch c.kind {
            case .scriptlet: kind = .scriptlet
            case .procedural: kind = .procedural
            case .html: kind = .html
            case .hide: continue
            }
            let body = kind == .scriptlet ? normalizedCall(c.body) : c.body
            if c.isException {
                if c.includeHosts.isEmpty {
                    index.globalExceptions.insert(body)
                } else {
                    for h in c.includeHosts { index.exceptions[h, default: []].append(body) }
                }
                continue
            }
            if kind == .scriptlet {
                let name = scriptletName(body)
                if name.isEmpty { continue }
                if !ScriptletCatalog.implemented.contains(name) {
                    index.missingScriptlets[name, default: 0] += 1
                    continue
                }
                if ScriptletCatalog.trustedOnly.contains(name) && !c.trusted {
                    index.missingScriptlets["\(name) (list not trusted)", default: 0] += 1
                    continue
                }
                index.scriptletCount += 1
            } else {
                index.proceduralCount += 1
            }
            let i = index.entries.count
            index.entries.append(Entry(kind: kind, body: body, hosts: c.includeHosts, notHosts: c.excludeHosts, trusted: c.trusted))
            if c.includeHosts.isEmpty {
                index.generic.append(i)
            } else {
                for h in Set(c.includeHosts) { index.byHost[h, default: []].append(i) }
            }
        }
        // Page-level exceptions from network filters (@@||site^$document, $elemhide, ...).
        for f in parsed.network where f.isException {
            var bits: PageException = []
            if f.types == ["document"] || f.elemhide { bits = .all }
            if f.generichide { bits.insert(.generic) }
            if f.specifichide { bits.insert(.specific) }
            guard !bits.isEmpty else { continue }
            var hosts: [String] = []
            switch f.pattern {
            case .hostname(let h): hosts = [h]
            case .any: hosts = f.includeDomains
            default: continue  // address patterns can't be matched by hostname
            }
            for h in hosts { index.pageExceptions[h, default: 0] |= bits.rawValue }
        }
        return index
    }

    /// "name, a, b" with ".js" dropped and spaces around commas normalized,
    /// so exceptions match the filters they cancel.
    static func normalizedCall(_ body: String) -> String {
        var parts = body.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        if var first = parts.first {
            if first.hasSuffix(".js") { first.removeLast(3) }
            parts[0] = first
        }
        return parts.joined(separator: ", ")
    }

    static func scriptletName(_ body: String) -> String {
        String(body.split(separator: ",", maxSplits: 1).first ?? "").trimmingCharacters(in: .whitespaces)
    }

    // MARK: Lookup

    /// Hostnames to look up for a page: the host, its parent domains, and
    /// entity forms ("google.*" for "www.google.co.uk").
    static func keys(for host: String) -> [String] {
        let labels = host.split(separator: ".").map(String.init)
        var out: [String] = []
        for i in 0..<labels.count {
            let suffix = labels[i...].joined(separator: ".")
            out.append(suffix)
            if i < labels.count - 1 { out.append(labels[i] + ".*") }
        }
        return out
    }

    /// The scriptlets and procedural filters for a page on `host`, ready for
    /// Scriptlets.js / Procedural.js.
    func lookup(host rawHost: String) -> (scriptlets: [[String: Any]], procedural: [[String: Any]]) {
        let host = rawHost.lowercased()
        let keys = Self.keys(for: host)
        var page: PageException = []
        for k in keys { if let bits = pageExceptions[k] { page.formUnion(PageException(rawValue: bits)) } }
        if page.contains(.all) { return ([], []) }

        var excepted = globalExceptions
        for k in keys { excepted.formUnion(exceptions[k] ?? []) }
        let noScriptlets = excepted.contains("")

        var candidates: [Int] = []
        if !page.contains(.specific) { for k in keys { candidates += byHost[k] ?? [] } }
        if !page.contains(.generic) { candidates += generic }

        var scriptlets: [[String: Any]] = []
        var procedural: [[String: Any]] = []
        var seen = Set<Int>()
        for i in candidates where seen.insert(i).inserted {
            let e = entries[i]
            if excepted.contains(e.body) { continue }
            if e.notHosts.contains(where: { keys.contains($0) }) { continue }
            switch e.kind {
            case .scriptlet:
                if noScriptlets { continue }
                scriptlets.append(["b": e.body, "h": e.hosts, "n": e.notHosts, "t": e.trusted])
            case .procedural, .html:
                procedural.append(["s": e.body, "h": e.hosts, "n": e.notHosts, "k": e.kind.rawValue])
            }
        }
        return (scriptlets, procedural)
    }
}

/// Scriptlets in Scriptlets.js (keep in step with its define() calls).
enum ScriptletCatalog {
    static let trustedOnly: Set<String> = [
        "trusted-set-constant", "trusted-set", "replace-node-text", "rpnt", "trusted-replace-node-text", "trusted-rpnt",
        "trusted-prevent-fetch", "trusted-prevent-xhr", "trusted-replace-fetch-response", "trusted-rpfr",
        "trusted-replace-xhr-response", "trusted-set-attr", "trusted-set-local-storage-item",
        "trusted-set-session-storage-item", "trusted-set-cookie", "trusted-set-cookie-reload", "trusted-replace-argument",
        "trusted-replace-outbound-text", "trusted-suppress-native-method", "trusted-override-element-method",
        "trusted-prevent-dom-bypass", "trusted-click-element", "trusted-create-html",
        "trusted-json-edit", "trusted-json-edit-fetch-response", "trusted-json-edit-xhr-response",
        "trusted-edit-inbound-object",
    ]

    static let implemented: Set<String> = trustedOnly.union([
        "set-constant", "set", "abort-on-property-read", "aopr", "abort-on-property-write", "aopw",
        "abort-current-script", "acs", "abort-current-inline-script", "acis", "abort-on-stack-trace", "aost",
        "no-window-open-if", "nowoif", "prevent-window-open", "window.open-defuser",
        "remove-node-text", "rmnt", "no-setTimeout-if", "nostif", "setTimeout-defuser",
        "no-setInterval-if", "nosiif", "setInterval-defuser", "nano-setInterval-booster", "nano-sib", "adjust-setInterval",
        "nano-setTimeout-booster", "nano-stb", "adjust-setTimeout", "no-requestAnimationFrame-if", "norafif",
        "addEventListener-defuser", "aeld", "prevent-addEventListener", "no-fetch-if", "prevent-fetch",
        "no-xhr-if", "prevent-xhr", "noeval-if", "prevent-eval-if", "noeval", "silent-noeval", "noeval-silent",
        "json-prune", "json-prune-fetch-response", "json-prune-xhr-response", "xml-prune", "m3u-prune",
        "json-edit", "json-edit-fetch-response", "json-edit-xhr-response",
        "remove-attr", "ra", "remove-class", "rc", "set-attr", "href-sanitizer", "disable-newtab-links",
        "set-local-storage-item", "set-session-storage-item", "remove-cookie", "cookie-remover",
        "set-cookie", "set-cookie-reload", "nowebrtc", "nofab", "fuckadblock.js-3.2.0", "nobab", "bab-defuser", "nobab2",
        "popads-dummy", "popads.net", "refresh-defuser", "alert-buster", "window-close-if", "prevent-canvas",
        "prevent-navigation", "prevent-innerHTML", "spoof-css",
    ])
}
