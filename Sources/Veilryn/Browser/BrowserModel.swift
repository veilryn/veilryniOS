import Network
import Observation
import os
import SwiftUI
import UIKit
import WebKit

/// A page load that failed, shown as Veilryn's error screen.
struct PageError: Equatable {
    var url: URL?
    var message: String
}

/// A JavaScript alert/confirm/prompt waiting for the user.
struct PageDialog: Identifiable {
    enum Kind { case alert, confirm, prompt(defaultText: String) }
    let id = UUID()
    var kind: Kind
    var message: String
    var host: String
}

/// One browsing session around a single WKWebView (tabs come later).
/// Every network request it makes is one the user caused: typing an
/// address or search, or following the page they opened.
@MainActor
@Observable
final class BrowserModel: NSObject {
    let webView: WKWebView
    var searchEngine: SearchEngine = .duckDuckGo

    /// The start screen is showing instead of the web view.
    var showingStart = true
    private(set) var url: URL?
    private(set) var title: String?
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var error: PageError?
    var dialog: PageDialog?
    /// A window the page opened after a tap; shown as a sheet.
    var popup: PopupWindow?
    /// No network path (Airplane Mode, no signal). Read from the device;
    /// NWPathMonitor sends nothing over the network.
    private(set) var isOffline = false

    /// WebKit doesn't fail loads while offline: it holds them until the
    /// network returns. Show that instead of an endless progress line.
    var waitingForNetwork: Bool { isOffline && isLoading && error == nil }

    private var webCanGoBack = false
    private var webCanGoForward = false
    private var hasPage: Bool { url != nil }

    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var dialogReply: ((String?) -> Void)?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()

    override init() {
        let config = WKWebViewConfiguration()
        // Persistent cookies and storage, like Safari. Private tabs and
        // clearing data come with the privacy step.
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all  // no autoplay with sound
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        // WKWebView's default user agent lacks Safari's "Version/x Safari/604.1",
        // which makes some sites serve broken pages and makes Veilryn stand out.
        // Match Safari on this iOS version instead.
        let os = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
        config.applicationNameForUserAgent = "Version/\(os) Mobile/15E148 Safari/604.1"

        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true

        // WKWebView reports these on the main thread.
        func watch<V>(_ keyPath: KeyPath<WKWebView, V>) -> NSKeyValueObservation {
            webView.observe(keyPath, options: [.initial, .new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncFromWebView() }
            }
        }
        observations = [
            watch(\.url), watch(\.title), watch(\.isLoading),
            watch(\.estimatedProgress), watch(\.canGoBack), watch(\.canGoForward),
        ]

        pathMonitor.pathUpdateHandler = { [weak self] path in
            // A VPN tunnel (interface type "other") stays up in Airplane Mode,
            // so iOS still reports the path as satisfied. Online means a real
            // link underneath: Wi-Fi, cellular or wired Ethernet.
            let physical: [NWInterface.InterfaceType] = [.wifi, .cellular, .wiredEthernet]
            let hasLink = path.availableInterfaces.contains { physical.contains($0.type) }
            let offline = path.status != .satisfied || !hasLink
            MainActor.assumeIsolated {
                guard let self, self.isOffline != offline else { return }
                let interfaces = path.availableInterfaces.map { "\($0.type)" }.joined(separator: ",")
                webLog.notice("network \(offline ? "offline" : "online", privacy: .public), interfaces [\(interfaces, privacy: .public)]")
                self.isOffline = offline
            }
        }
        pathMonitor.start(queue: .main)
    }

    private func syncFromWebView() {
        url = webView.url
        title = webView.title
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
        webCanGoBack = webView.canGoBack
        webCanGoForward = webView.canGoForward
    }

    // MARK: Navigation

    /// Away from the start screen there's always somewhere to go back to:
    /// the previous page, or the start screen itself.
    var canGoBack: Bool { !showingStart }
    var canGoForward: Bool { showingStart ? hasPage : webCanGoForward }

    /// Opens what the user typed: a web address, or a DuckDuckGo search.
    func open(_ input: String) {
        guard let target = AddressResolver.resolve(input, engine: searchEngine) else { return }
        error = nil
        showingStart = false
        webView.load(URLRequest(url: target))
    }

    func goBack() {
        if error != nil {
            error = nil
            if !hasPage { showingStart = true }
        } else if webCanGoBack {
            webView.goBack()
        } else {
            showingStart = true  // back from the first page returns to the start screen
        }
    }

    func goForward() {
        if showingStart {
            if hasPage { showingStart = false }
        } else {
            webView.goForward()
        }
    }

    func reloadOrStop() {
        if isLoading {
            webView.stopLoading()
        } else if let failed = error?.url {
            error = nil
            webView.load(URLRequest(url: failed))
        } else {
            webView.reload()
        }
    }

    // MARK: Dialogs

    func closePopup() {
        popup = nil
    }

    func answerDialog(_ value: String?) {
        let reply = dialogReply
        dialogReply = nil
        dialog = nil
        reply?(value)
    }

    func presentDialog(_ kind: PageDialog.Kind, _ message: String, frame: WKFrameInfo) async -> String? {
        answerDialog(nil)  // never leave an earlier page waiting
        return await withCheckedContinuation { continuation in
            dialogReply = { continuation.resume(returning: $0) }
            dialog = PageDialog(kind: kind, message: message, host: frame.securityOrigin.host)
        }
    }
}

// MARK: - WKNavigationDelegate

extension BrowserModel: WKNavigationDelegate {
    /// Which navigations a web view may make. Shared with popup windows.
    static func policy(for navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let target = navigationAction.request.url, let scheme = target.scheme?.lowercased() else {
            return .cancel
        }
        if ["http", "https", "about", "blob", "data"].contains(scheme) {
            return .allow
        }
        // mailto:, tel:, maps and app links: hand to iOS, but only when the
        // user tapped a link. Pages can't open other apps on their own.
        webLog.notice("non-web link, scheme \(scheme, privacy: .public), tapped \(navigationAction.navigationType == .linkActivated)")
        if navigationAction.navigationType == .linkActivated {
            await UIApplication.shared.open(target)
        }
        return .cancel
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        await Self.policy(for: navigationAction)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        webLog.notice("load started")
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        webLog.notice("load committed")
        error = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webLog.notice("load finished")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        show(error, stage: "before commit")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        show(error, stage: "after commit")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webLog.error("web content process terminated, reloading")
        webView.reload()
    }

    private func show(_ error: Error, stage: String) {
        let ns = error as NSError
        webLog.notice("load failed \(stage, privacy: .public): \(ns.domain, privacy: .public) \(ns.code, privacy: .public)")
        // Cancelled loads (a new navigation started, or a link we cancelled
        // above) aren't failures.
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }  // frame load interrupted
        let failed = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        self.error = PageError(url: failed, message: ns.localizedDescription)
    }
}

// MARK: - WKUIDelegate

extension BrowserModel: WKUIDelegate {
    /// New windows. Plain target="_blank" links open in this view until
    /// tabs exist. Script-opened windows (window.open after a tap) get a
    /// real window, shown as a sheet, because the page needs a handle to
    /// it (sign-in and payment flows). WebKit only asks here after a tap:
    /// javaScriptCanOpenWindowsAutomatically is off.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        webLog.notice("new window requested, link tap \(navigationAction.navigationType == .linkActivated)")
        if navigationAction.navigationType == .linkActivated {
            webView.load(navigationAction.request)
            return nil
        }
        let window = PopupWindow(configuration: configuration, owner: self)
        popup = window
        return window.webView
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = await presentDialog(.alert, message, frame: frame)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        await presentDialog(.confirm, message, frame: frame) != nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        await presentDialog(.prompt(defaultText: defaultText ?? ""), prompt, frame: frame)
    }
}

private let webLog = Logger(subsystem: "io.github.veilryn.Veilryn", category: "web")
