import Foundation
import os
import WebKit

/// One filter list from the bundled catalog (uBlock Origin's list names,
/// groups, default state and addresses).
struct FilterListInfo: Codable, Identifiable, Sendable, Hashable {
    let id: String
    let title: String
    let group: String
    let parent: String?
    let defaultOn: Bool
    let urls: [String]
    let lang: String?
    let support: String?
}

/// Veilryn's ad and tracker blocker: filter lists in, WebKit content-rule
/// lists out, applied to every web view. Lists are only downloaded when
/// the user asks (Update now, choosing a preset or lists), or by the
/// automatic update the user can switch on.
@MainActor
public final class VeilrynBlocker {
    // MARK: Catalog and presets

    nonisolated static let catalog: [FilterListInfo] = {
        struct File: Decodable { let lists: [FilterListInfo] }
        guard let url = Bundle.module.url(forResource: "FilterLists", withExtension: "json", subdirectory: "BlockingResources"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.lists
    }()

    static let groupTitles: [String: String] = [
        "default": "Built-in", "ads": "Ads", "privacy": "Privacy", "malware": "Malware protection, security",
        "multipurpose": "Multipurpose", "annoyances": "Annoyances", "regions": "Regions, languages",
    ]

    public enum Preset: String, CaseIterable, Identifiable, Codable {
        case basic, balanced, strict, custom
        public var id: String { rawValue }
        var label: String { rawValue.capitalized }

        /// The same selections as desktop Veilryn (privacy/core/src/presets.rs).
        var lists: Set<String>? {
            let basic: Set<String> = Set(VeilrynBlocker.catalog.filter(\.defaultOn).map(\.id))
            let balanced = basic.union(["adguard-spyware-url", "block-lan", "curben-phishing"])
            switch self {
            case .basic: return basic
            case .balanced: return balanced
            case .strict:
                return balanced.union(["adguard-generic", "fanboy-thirdparty_social", "adguard-social", "fanboy-social",
                                       "ublock-cookies-easylist", "ublock-annoyances", "easylist-annoyances"])
            case .custom: return nil
            }
        }

        var description: String {
            switch self {
            case .basic: "uBlock Origin's own default filter lists."
            case .balanced: "Defaults plus URL tracking protection, phishing and local-network protection. Rarely breaks sites."
            case .strict: "Balanced plus aggressive ad, social-widget, cookie-notice and annoyance lists."
            case .custom: "Your own choice of filter lists."
            }
        }

        var warning: String? {
            self == .strict
                ? "Strict can break parts of some websites (comment sections, embedded posts, logins). If a site misbehaves, switch Ad blocking off for it or choose Balanced."
                : nil
        }
    }

    // MARK: State

    public enum Status: Equatable {
        case idle
        case downloading(done: Int, total: Int)
        case compiling
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloading, .compiling: true
            default: false
            }
        }
    }

    /// Saved between launches (Application Support/Blocking/state.json).
    struct SavedState: Codable {
        var preset: Preset = .basic
        var enabled: Set<String> = Preset.basic.lists ?? []
        var autoUpdate = false
        var trustedSites: [String] = []
        var downloaded: [String: Date] = [:]
        var generation = 0
        var networkChunks = 0
        var compiledLists: Set<String> = []
        var stats: CompiledRules.Stats?
    }

    private(set) var state = SavedState()
    public private(set) var status: Status = .idle
    /// The compiled rule lists currently in force.
    private(set) var ruleLists: [WKContentRuleList] = []
    /// Hosts opened anyway after the strict-blocking notice (this session only).
    private(set) var temporarilyAllowed: Set<String> = []
    /// Scriptlets and procedural filters by site (Application Support/Blocking/injection.json).
    private var injection: InjectionIndex?
    private(set) var injectionStats: (scriptlets: Int, procedural: Int, missing: [String: Int])?

    public var preset: Preset { state.preset }
    var enabledLists: Set<String> { state.enabled }
    var autoUpdate: Bool { state.autoUpdate }
    var trustedSites: [String] { state.trustedSites }
    var stats: CompiledRules.Stats? { state.stats }
    var downloaded: [String: Date] { state.downloaded }
    public var isActive: Bool { !ruleLists.isEmpty }
    /// The selection differs from what's compiled (needs Apply).
    var hasPendingChanges: Bool { state.enabled != state.compiledLists }
    var lastUpdated: Date? {
        state.enabled.compactMap { state.downloaded[$0] }.min()
    }

    /// Lists come back every four days with automatic updates on (uBO's lists expire in 4–5 days).
    static let updateInterval: TimeInterval = 4 * 24 * 3600

    private var controllers: [ObjectIdentifier: Attached] = [:]
    private let store = WKContentRuleListStore.default()!
    private let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Blocking", isDirectory: true)
    }()
    private var listsDirectory: URL { directory.appendingPathComponent("lists", isDirectory: true) }
    private var stateURL: URL { directory.appendingPathComponent("state.json") }
    private var injectionURL: URL { directory.appendingPathComponent("injection.json") }

    /// Veilryn's scriptlet library and procedural engine (bundled).
    private static let scriptMarker = "/*veilryn-block*/\n"
    private static let scriptletLibrary = bundledScript("Scriptlets")
    private static let proceduralLibrary = bundledScript("Procedural")
    private static func bundledScript(_ name: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "js", subdirectory: "BlockingResources"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    /// The one blocker for the app; created on first use, on the main actor.
    public static let shared = VeilrynBlocker()

    public init() {
        try? FileManager.default.createDirectory(at: listsDirectory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: stateURL), let saved = try? JSONDecoder().decode(SavedState.self, from: data) {
            state = saved
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateURL, options: .atomic)
    }

    // MARK: Start-up

    /// Loads the rule lists compiled last time (no network), then runs the
    /// automatic update if the user switched it on and it's due.
    public func start() async {
        var lists: [WKContentRuleList] = []
        for id in identifiers(generation: state.generation, chunks: state.networkChunks) {
            if let list = try? await store.contentRuleList(forIdentifier: id) { lists.append(list) }
        }
        let url = injectionURL
        let index = await Task.detached(priority: .userInitiated) { () -> InjectionIndex? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(InjectionIndex.self, from: data)
        }.value
        if lists.count == state.networkChunks + 1 && state.networkChunks > 0 && (index != nil || state.compiledLists.isEmpty) {
            setInjection(index)
            install(lists)
        } else if !state.compiledLists.isEmpty {
            // Compiled lists went missing (WebKit cache cleared): rebuild from the saved files.
            await rebuild()
        }
        await autoUpdateIfDue()
    }

    func autoUpdateIfDue() async {
        guard state.autoUpdate, !status.isBusy else { return }
        let due = state.enabled.contains { id in
            guard let date = state.downloaded[id] else { return true }
            return Date().timeIntervalSince(date) > Self.updateInterval
        }
        if due { await update(onlyMissing: false) }
    }

    // MARK: Settings

    func setAutoUpdate(_ on: Bool) {
        state.autoUpdate = on
        save()
        if on { Task { await autoUpdateIfDue() } }
    }

    /// Chooses a preset and downloads what it needs (the user asked).
    public func apply(preset: Preset) async {
        state.preset = preset
        if let lists = preset.lists { state.enabled = lists }
        save()
        await update(onlyMissing: true)
    }

    func setList(_ id: String, enabled: Bool) {
        if enabled { state.enabled.insert(id) } else { state.enabled.remove(id) }
        state.preset = Preset.allCases.first { $0.lists == state.enabled } ?? .custom
        save()
    }

    /// Applies list changes from the lists screen.
    func applyListChanges() async {
        await update(onlyMissing: true)
    }

    // MARK: Per-site switch (uBO's "power" switch, trusted sites)

    func isTrusted(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return state.trustedSites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Blocking applies to a page on `host`.
    public func isOn(for host: String?) -> Bool {
        guard isActive, blockingOn else { return false }
        guard let host = host?.lowercased() else { return true }
        return !isTrusted(host) && !temporarilyAllowed.contains(host)
    }

    /// Per-site switch as the panel shows it: on unless the site was turned off.
    public func setSiteBlocking(_ host: String, on: Bool) {
        setTrusted(host, !on)
    }

    /// Browser-wide switch. Off: Veilryn adds no rules or scripts, and Mozilla's own protection applies.
    public var blockingOn: Bool = UserDefaults.standard.object(forKey: "veilryn.blocking.on") as? Bool ?? true {
        didSet { UserDefaults.standard.set(blockingOn, forKey: "veilryn.blocking.on") }
    }

    /// Veilryn's rules are the ones in force (compiled and switched on).
    public var isRulesOn: Bool { isActive && blockingOn }

    func setTrusted(_ host: String, _ trusted: Bool) {
        let h = Self.siteKey(host)
        if trusted {
            if !state.trustedSites.contains(h) { state.trustedSites.append(h) }
        } else {
            state.trustedSites.removeAll { $0 == h || host.lowercased() == $0 || host.lowercased().hasSuffix("." + $0) }
        }
        state.trustedSites.sort()
        save()
    }

    func removeTrusted(_ site: String) {
        state.trustedSites.removeAll { $0 == site }
        save()
    }

    func allowTemporarily(_ host: String) {
        temporarilyAllowed.insert(host.lowercased())
    }

    /// The hostname without "www.", which is what uBO's switch stores.
    static func siteKey(_ host: String) -> String {
        let h = host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    // MARK: Web views

    /// A web view's content controller, whether its current page wants the
    /// rules (site switch), and which rule lists it actually has.
    final class Attached {
        weak var controller: WKUserContentController?
        var wantsRules = true
        var applied: [WKContentRuleList] = []
        init(_ controller: WKUserContentController) { self.controller = controller }
    }

    /// Registers a web view's content controller; the rules are added now and
    /// adjusted per page by `prepare(_:for:)`.
    public func attach(_ controller: WKUserContentController) {
        let entry = Attached(controller)
        controllers[ObjectIdentifier(controller)] = entry
        apply(entry)
    }

    /// Called before every main-frame navigation: the site switch decides
    /// whether this page gets the rules.
    public func prepare(_ controller: WKUserContentController, for url: URL?) {
        guard let entry = controllers[ObjectIdentifier(controller)] else { return }
        let scheme = url?.scheme?.lowercased()
        let isWeb = scheme == "http" || scheme == "https"
        entry.wantsRules = !isWeb || isOn(for: url?.host)
        apply(entry)
        installScripts(controller, host: isWeb && entry.wantsRules ? url?.host : nil)
    }

    /// The site's scriptlets (page world) and procedural filters (isolated
    /// world), for every frame, at document start. Each frame applies only
    /// the filters for its own hostname.
    private func installScripts(_ controller: WKUserContentController, host: String?) {
        // Only Veilryn's own scripts are replaced; the browser's stay.
        var scripts: [WKUserScript] = []
        defer { controller.replaceUserScripts(marked: Self.scriptMarker, with: scripts) }
        guard let host, let injection, !ruleLists.isEmpty else { return }
        let (scriptlets, procedural) = injection.lookup(host: host)
        blockLog.notice("page filters for \(host, privacy: .private): \(scriptlets.count) scriptlets, \(procedural.count) procedural")
        if !scriptlets.isEmpty, let json = Self.jsonLiteral(scriptlets) {
            scripts.append(WKUserScript(
                source: Self.scriptMarker + Self.scriptletLibrary + "\nveilrynScriptlets(" + json + ");",
                injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if !procedural.isEmpty, let json = Self.jsonLiteral(procedural) {
            scripts.append(WKUserScript(
                source: Self.scriptMarker + Self.proceduralLibrary + "\nveilrynProcedural(" + json + ");",
                injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        }
    }

    private static func jsonLiteral(_ value: [[String: Any]]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func setInjection(_ index: InjectionIndex?) {
        injection = index
        injectionStats = index.map { ($0.scriptletCount, $0.proceduralCount, $0.missingScriptlets) }
    }

    private func apply(_ entry: Attached) {
        guard let controller = entry.controller else { return }
        let wanted = entry.wantsRules ? ruleLists : []
        guard wanted.map(ObjectIdentifier.init) != entry.applied.map(ObjectIdentifier.init) else { return }
        controller.removeAllContentRuleLists()
        wanted.forEach(controller.add)
        entry.applied = wanted
    }

    private func install(_ lists: [WKContentRuleList]) {
        ruleLists = lists
        controllers = controllers.filter { $0.value.controller != nil }
        controllers.values.forEach(apply)
    }

    // MARK: Updating

    /// Downloads the enabled lists (all, or only those not downloaded yet),
    /// then rebuilds the rules.
    public func update(onlyMissing: Bool) async {
        guard !status.isBusy else { return }
        let wanted = Self.catalog.filter { state.enabled.contains($0.id) }
        let toFetch = onlyMissing ? wanted.filter { state.downloaded[$0.id] == nil } : wanted
        var failures: [String] = []
        if !toFetch.isEmpty {
            status = .downloading(done: 0, total: toFetch.count)
            for (i, list) in toFetch.enumerated() {
                do {
                    let text = try await ListDownloader.fetch(list)
                    try text.write(to: listsDirectory.appendingPathComponent("\(list.id).txt"), atomically: true, encoding: .utf8)
                    state.downloaded[list.id] = Date()
                } catch {
                    blockLog.error("download failed for \(list.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    failures.append(list.title)
                }
                status = .downloading(done: i + 1, total: toFetch.count)
            }
            save()
        }
        await rebuild()
        if !failures.isEmpty, status == .idle {
            status = .failed("Couldn't download: \(failures.joined(separator: ", ")). The other lists are in use.")
        }
    }

    /// Parses the saved lists and compiles them into WebKit rule lists.
    public func rebuild() async {
        status = .compiling
        let ids = state.enabled.filter { state.downloaded[$0] != nil }
        let dir = listsDirectory
        let parsed = await Task.detached(priority: .userInitiated) { () -> ParsedFilters in
            // uBO's own lists first: a filter found in several lists keeps their trust.
            let order = ids.sorted { ($0.hasPrefix("ublock-") ? 0 : 1, $0) < ($1.hasPrefix("ublock-") ? 0 : 1, $1) }
            let texts = order.compactMap { id in
                (try? String(contentsOf: dir.appendingPathComponent("\(id).txt"), encoding: .utf8)).map { (id: id, text: $0) }
            }
            return FilterParser.parse(lists: texts)
        }.value
        let injectionFile = injectionURL
        let index = await Task.detached(priority: .userInitiated) { () -> InjectionIndex in
            let index = InjectionIndex.build(from: parsed)
            if let data = try? JSONEncoder().encode(index) { try? data.write(to: injectionFile, options: .atomic) }
            return index
        }.value

        let invalid = await SelectorValidator.invalidSelectors(
            in: parsed.cosmetic.filter { $0.kind == .hide && !$0.isException }.map(\.body))
        let compiled = await Task.detached(priority: .userInitiated) {
            ContentRuleCompiler.compile(parsed, invalidSelectors: invalid)
        }.value

        let generation = state.generation + 1
        let newIDs = identifiers(generation: generation, chunks: compiled.networkChunks.count)
        let sources = compiled.networkChunks + [compiled.cosmetic]
        var lists: [WKContentRuleList] = []
        do {
            for (id, json) in zip(newIDs, sources) {
                guard let list = try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) else {
                    throw CocoaError(.featureUnsupported)
                }
                lists.append(list)
            }
        } catch {
            blockLog.error("compile failed: \(error.localizedDescription, privacy: .public)")
            for id in newIDs { try? await store.removeContentRuleList(forIdentifier: id) }
            status = .failed("WebKit couldn't compile the filters: \(error.localizedDescription)")
            return
        }
        // Swap in the new generation, then remove the old one.
        let oldIDs = identifiers(generation: state.generation, chunks: state.networkChunks)
        state.generation = generation
        state.networkChunks = compiled.networkChunks.count
        state.compiledLists = state.enabled
        state.stats = compiled.stats
        save()
        setInjection(index)
        install(ids.isEmpty ? [] : lists)
        for id in oldIDs { try? await store.removeContentRuleList(forIdentifier: id) }
        status = .idle
    }

    private func identifiers(generation: Int, chunks: Int) -> [String] {
        (0..<chunks).map { "veilryn-\(generation)-network-\($0)" } + ["veilryn-\(generation)-cosmetic"]
    }
}

// MARK: - Downloading

/// Fetches a list with no cookies, no cache and a browser-like user agent,
/// trying each of the list's addresses in turn, and inlines `!#include`.
enum ListDownloader {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"]
        return URLSession(configuration: config)
    }()

    static let maxSize = 40 * 1024 * 1024

    struct Failed: LocalizedError { let errorDescription: String? }

    static func fetch(_ list: FilterListInfo) async throws -> String {
        var lastError: Error = Failed(errorDescription: "No address")
        for address in list.urls {
            guard let url = URL(string: address), url.scheme == "https" else { continue }
            do {
                let text = try await get(url)
                return try await resolveIncludes(text, base: url, depth: 0)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    static func get(_ url: URL) async throws -> String {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failed(errorDescription: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        guard data.count < maxSize else { throw Failed(errorDescription: "List too large") }
        let text = String(decoding: data, as: UTF8.self)
        // A captive portal or error page instead of a list.
        guard !text.hasPrefix("<") else { throw Failed(errorDescription: "Not a filter list") }
        return text
    }

    /// `!#include file.txt`: same folder on the same server only, as uBO.
    static func resolveIncludes(_ text: String, base: URL, depth: Int) async throws -> String {
        guard text.contains("!#include "), depth < 3 else { return text }
        var out: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("!#include ") else { out.append(String(line)); continue }
            let path = trimmed.dropFirst("!#include ".count).trimmingCharacters(in: .whitespaces)
            guard !path.contains(".."), !path.contains("://"), !path.hasPrefix("/"),
                  let url = URL(string: path, relativeTo: base)?.absoluteURL, url.host == base.host else { continue }
            let sub = try await get(url)
            out.append(try await resolveIncludes(sub, base: url, depth: depth + 1))
        }
        return out.joined(separator: "\n")
    }
}

// MARK: - Selector validation

/// Finds selectors WebKit's CSS parser rejects, so one bad selector can't
/// spoil a batch of hiding rules. Runs in an offline, blank web view.
@MainActor
enum SelectorValidator {
    static func invalidSelectors(in selectors: [String]) async -> Set<String> {
        guard !selectors.isEmpty else { return [] }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        let script = """
        const bad = [];
        for (const s of selectors) { try { document.querySelector(s); } catch (e) { bad.push(s); } }
        return bad;
        """
        do {
            let result = try await webView.callAsyncJavaScript(script, arguments: ["selectors": selectors], contentWorld: .defaultClient)
            return Set(result as? [String] ?? [])
        } catch {
            blockLog.error("selector check failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }
}

let blockLog = os.Logger(subsystem: "io.github.veilryn.Veilryn", category: "blocking")
