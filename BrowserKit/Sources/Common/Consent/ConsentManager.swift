// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit

/// Cookie and consent management: answers supported consent banners with the
/// user's choices, using Consent-O-Matic's engine and rules (MIT, CAVI, Aarhus
/// University; licence in ConsentResources/; not an official Consent-O-Matic
/// project). Rules are bundled and nothing is sent anywhere.
@MainActor
public final class ConsentManager: NSObject, WKScriptMessageHandlerWithReply {
    public static let shared = ConsentManager()

    /// What happened with a page's banner.
    public enum State: String {
        case searching, none, handled, needs, error

        /// Frames report separately; a page shows its most significant state.
        var rank: Int {
            switch self {
            case .searching: 0
            case .none: 1
            case .handled: 2
            case .needs: 3
            case .error: 4
            }
        }
    }

    /// Optional categories and Consent-O-Matic's consent types for each, as on
    /// desktop. Strictly necessary is always accepted and isn't listed.
    public static let categories: [(id: String, title: String, types: [String])] = [
        ("functional", "Functional", ["A"]),
        ("analytics", "Analytics", ["B"]),
        ("advertising", "Advertising", ["F", "D"]),
        ("personalization", "Personalization", ["E"]),
        ("social", "Social media", ["X"]),
    ]

    private final class PageStatus {
        let url: URL?
        let state: State
        init(url: URL?, state: State) {
            self.url = url
            self.state = state
        }
    }

    private static let handlerName = "veilrynConsent"
    private static let marker = "/*veilryn-consent*/\n"
    static let world = WKContentWorld.world(name: "VeilrynConsent")

    private let defaults: UserDefaults
    private var privateOffSites: Set<String> = []
    private let statuses = NSMapTable<WKWebView, PageStatus>.weakToStrongObjects()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: Settings

    /// Automatic consent management (on by default, as on desktop).
    public var isOn: Bool {
        get { defaults.object(forKey: "veilryn.consent.on") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "veilryn.consent.on") }
    }

    /// The optional categories the user accepts. Empty by default: reject all.
    public var accepted: Set<String> {
        get { Set(defaults.stringArray(forKey: "veilryn.consent.accepted") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "veilryn.consent.accepted") }
    }

    private var savedOffSites: Set<String> {
        get { Set(defaults.stringArray(forKey: "veilryn.consent.offSites") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "veilryn.consent.offSites") }
    }

    /// Whether consent management runs for pages on `host`.
    public func isOn(for host: String?, isPrivate: Bool) -> Bool {
        guard isOn, let host = host?.lowercased() else { return false }
        return !savedOffSites.contains(host) && !(isPrivate && privateOffSites.contains(host))
    }

    /// The per-site switch. Choices made in private tabs stay in memory.
    public func setSite(_ host: String, on: Bool, isPrivate: Bool) {
        let host = host.lowercased()
        if on {
            privateOffSites.remove(host)
            savedOffSites.remove(host)
        } else if isPrivate {
            privateOffSites.insert(host)
        } else {
            savedOffSites.insert(host)
        }
    }

    var consentTypes: [String: Bool] {
        let accepted = accepted
        var types: [String: Bool] = [:]
        for category in Self.categories {
            for type in category.types { types[type] = accepted.contains(category.id) }
        }
        return types
    }

    // MARK: Web views

    private static func resource(_ name: String, _ type: String, _ folder: String = "ConsentResources") -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: type, subdirectory: folder),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    private static let rules = resource("rules", "json")

    /// The engine's ES modules joined into one classic script (user scripts can't
    /// be modules), followed by the adapter. The files themselves are unmodified.
    static let script: String = {
        let engine = ["Tools", "Matcher", "Detector", "Consent", "Action", "CMP", "ConsentEngine"]
            .map { resource($0, "js", "ConsentResources/engine") }
            .joined(separator: "\n")
            .components(separatedBy: "\n")
            .filter { !$0.hasPrefix("import ") }
            .joined(separator: "\n")
            .replacingOccurrences(of: "export default class", with: "class")
            .replacingOccurrences(of: "export class", with: "class")
        // The engine probes `chrome` for Chromium's closed shadow roots; WebKit has no such global.
        return marker + "(function () {\n\"use strict\";\nconst chrome = undefined;\n"
            + engine + "\n" + resource("bridge", "js") + "\n})();"
    }()

    /// Registers the app side for a web view's content controller. Safe to repeat.
    public func attach(_ controller: WKUserContentController) {
        controller.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: Self.world)
        controller.addScriptMessageHandler(self, contentWorld: Self.world, name: Self.handlerName)
    }

    /// Called before every main-frame navigation: adds or removes the engine.
    public func prepare(_ controller: WKUserContentController, for url: URL?) {
        let isWeb = url?.scheme == "http" || url?.scheme == "https"
        let scripts = isOn && isWeb ? [WKUserScript(source: Self.script,
                                                    injectionTime: .atDocumentStart,
                                                    forMainFrameOnly: false,
                                                    in: Self.world)] : []
        controller.replaceUserScripts(marked: Self.marker, with: scripts)
    }

    /// The state to show for the page a web view is on, if the engine reported one.
    public func state(for webView: WKWebView?) -> State? {
        guard let webView, let status = statuses.object(forKey: webView), status.url == webView.url else { return nil }
        return status.state
    }

    public func userContentController(_ userContentController: WKUserContentController,
                                      didReceive message: WKScriptMessage,
                                      replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let webView = message.webView else {
            return replyHandler(nil, "bad message")
        }
        switch body["type"] as? String {
        case "settings":
            // Frames follow their top-level page.
            let host = webView.url?.host
            let isPrivate = !webView.configuration.websiteDataStore.isPersistent
            guard isOn(for: host, isPrivate: isPrivate), let host else { return replyHandler(["active": false], nil) }
            replyHandler(["active": true, "host": host, "consentTypes": consentTypes, "rules": Self.rules], nil)
        case "status":
            if let state = (body["state"] as? String).flatMap(State.init) {
                record(state, for: webView, fresh: body["top"] as? Bool == true && state == .searching)
            }
            replyHandler(nil, nil)
        default:
            replyHandler(nil, "unknown message")
        }
    }

    private func record(_ state: State, for webView: WKWebView, fresh: Bool) {
        let current = statuses.object(forKey: webView)
        if fresh || current == nil || current?.url != webView.url || state.rank >= (current?.state.rank ?? 0) {
            statuses.setObject(PageStatus(url: webView.url, state: state), forKey: webView)
        }
    }
}
