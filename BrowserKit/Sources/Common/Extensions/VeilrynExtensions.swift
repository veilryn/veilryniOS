// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import WebKit
import os

/// A browser tab as extensions see it. The app's tab type adopts this.
@MainActor
public protocol ExtensionBrowserTab: AnyObject {
    var extensionWebView: WKWebView? { get }
    var extensionTitle: String? { get }
    var extensionURL: URL? { get }
    /// Whether the tab is playing audible media, and whether its audio is muted.
    var extensionIsPlayingAudio: Bool { get }
    var extensionIsMuted: Bool { get }
    func extensionSetMuted(_ muted: Bool)
    func extensionLoad(_ url: URL)
    func extensionReload()
    func extensionGoBack()
    func extensionGoForward()
}

/// The browser window as extensions see it: its tabs, and opening, selecting and closing them.
@MainActor
public protocol ExtensionBrowserWindow: AnyObject {
    var extensionTabs: [ExtensionBrowserTab] { get }
    var extensionActiveTab: ExtensionBrowserTab? { get }
    func extensionOpenTab(url: URL?, active: Bool) -> ExtensionBrowserTab?
    func extensionSelect(_ tab: ExtensionBrowserTab)
    func extensionClose(_ tab: ExtensionBrowserTab)
}

/// Veilryn's web extensions (Chrome and Firefox WebExtensions) on WebKit's own runtime, `WKWebExtension`
/// (iOS 18.4 and later). WebKit runs the extensions and their APIs; this class loads the installed packages,
/// tells WebKit about the browser's tabs, and answers its requests (new tabs, permissions).
/// Design and limits: `veilryn/docs/ios-extensions-research.md`.
@available(iOS 18.4, *)
@MainActor
public final class VeilrynExtensions: NSObject, WKWebExtensionControllerDelegate {
    public static let shared = VeilrynExtensions()

    /// Installed extensions, one folder each, named by the extension's Veilryn ID.
    public static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Extensions", isDirectory: true)
    }()

    /// One persistent store for all extensions' data (storage, cookies of extension pages); fixed so it survives launches.
    private static let storeID = UUID(uuidString: "5E1C7A0B-6F2D-4C84-9B1E-7A3D0F2B9C61")!

    public let controller: WKWebExtensionController
    /// The browser window extensions see. Private tabs are never shown to extensions.
    public weak var browser: ExtensionBrowserWindow? {
        didSet { polyfillBridge?.browser = browser }
    }

    private lazy var window = WindowAdapter(owner: self)
    private var adapters: [ObjectIdentifier: TabAdapter] = [:]
    /// Bridges polyfilled `browser.downloads.*` calls to native downloads.
    private let polyfillBridge: WebViewPolyfill?
    private let log = os.Logger(subsystem: "io.github.veilryn.Veilryn", category: "extensions")

    override private init() {
        let configuration = WKWebExtensionController.Configuration(identifier: Self.storeID)
        // APIs WebKit doesn't implement on iOS (downloads) are filled in for every extension web view,
        // background pages included, by a script over this shared configuration template.
        let polyfills = WebViewPolyfill()
        polyfills.install(into: configuration.webViewConfiguration)
        polyfillBridge = polyfills
        WebViewPolyfill.activeInstance = polyfills
        controller = WKWebExtensionController(configuration: configuration)
        super.init()
        polyfills.sessionsSource = { [weak self] in self?.recentlyClosed ?? [] }
        controller.delegate = self
    }

    // MARK: Loading

    private static let pendingDirectory = directory.appendingPathComponent(".pending", isDirectory: true)
    private static let disabledKey = "veilryn.extensions.disabled"
    /// APIs extensions don't get: Veilryn has no native apps for them to talk to.
    private static let blockedAPIs: Set<String> = ["browser.runtime.connectNative", "browser.runtime.sendNativeMessage"]

    /// Every installed package by ID, loaded or not.
    private var packages: [String: WKWebExtension] = [:]
    /// IDs loaded at least once in this process. WebKit can't reliably load the same extension again in one
    /// process after unloading it, so re-enabling or updating one of these waits for the next launch.
    private var loadedThisLaunch: Set<String> = []
    /// IDs with a change (update, turning on) that takes effect at the next launch.
    public private(set) var needsRestart: Set<String> = []

    /// Extensions the user turned off: installed, not loaded.
    private var disabled: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.disabledKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.disabledKey) }
    }

    /// Recently closed tabs for the `browser.sessions` shim, most recent first, capped like Firefox's 25.
    private(set) var recentlyClosed: [[String: Any]] {
        get {
            guard let data = UserDefaults.standard.data(forKey: Self.recentlyClosedKey),
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
            return list
        }
        set {
            let capped = Array(newValue.prefix(25))
            if let data = try? JSONSerialization.data(withJSONObject: capped) {
                UserDefaults.standard.set(data, forKey: Self.recentlyClosedKey)
            }
        }
    }
    private static let recentlyClosedKey = "veilryn.extensions.recentlyClosed"

    /// Loads every installed extension. Called once at launch; nothing is fetched from the network.
    public func start() async {
        controller.didOpenWindow(window)
        applyPendingUpdates()
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: Self.directory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let id = folder.lastPathComponent.lowercased()
            do {
                let package = try await WKWebExtension(resourceBaseURL: folder)
                packages[id] = package
                if !disabled.contains(id) { try load(package, id: id) }
            } catch {
                log.error("couldn't load extension \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Updates staged in an earlier launch replace the installed copies before anything loads.
    private func applyPendingUpdates() {
        let fileManager = FileManager.default
        for staged in (try? fileManager.contentsOfDirectory(at: Self.pendingDirectory, includingPropertiesForKeys: nil)) ?? [] {
            let target = Self.directory.appendingPathComponent(staged.lastPathComponent, isDirectory: true)
            try? fileManager.removeItem(at: target)
            try? fileManager.moveItem(at: staged, to: target)
        }
    }

    private func load(_ package: WKWebExtension, id: String) throws {
        let context = WKWebExtensionContext(for: package)
        // Stable across launches, so the extension keeps its storage and its URLs.
        context.uniqueIdentifier = id
        if let base = URL(string: "webkit-extension://\(id)/") { context.baseURL = base }
        context.unsupportedAPIs = Self.blockedAPIs
        // The user agreed to these when installing (see `Pending.permissionSummary`); per-site access and
        // runtime permission prompts come with the Extensions screen.
        for permission in package.requestedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        for pattern in package.allRequestedMatchPatterns {
            context.setPermissionStatus(.grantedExplicitly, for: pattern)
        }
        loadedThisLaunch.insert(id)
        try controller.load(context)
        log.notice("loaded extension \(package.displayName ?? id, privacy: .public)")
        for error in context.errors + package.errors {
            log.error("\(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Wakes extensions' background scripts as a page starts loading: WebKit doesn't wake an idle one for a
    /// new page, and content scripts that ask it for settings (Dark Reader) would get no answer.
    /// shortcut: doesn't hold the navigation until they're up (Floorp waits up to 3 s); hold it if pages
    /// load before an extension is ready.
    public func pageWillLoad() {
        for context in controller.extensionContexts where context.webExtension.hasBackgroundContent {
            context.loadBackgroundContent { _ in }
        }
    }

    // MARK: Installing

    /// An unpacked package waiting for the user to confirm the install.
    public struct Pending {
        public let id: String
        public let name: String
        /// What the extension asks to do, for the confirmation prompt.
        public let permissionSummary: [String]
        let folder: URL
    }

    /// An installed extension as the panel shows it.
    public struct Installed {
        public let id: String
        public let name: String
        public let icon: UIImage?
        /// The extension's badge on the current tab ("3", "ON"), or empty.
        public let badge: String
        public let isOn: Bool
        public let hasOptions: Bool
        /// A change to it waits for the next launch.
        public let needsRestart: Bool
    }

    /// The installed extensions by name, with their action's icon and badge for the current tab.
    public var installed: [Installed] {
        packages.map { id, package in
            let action = context(for: id)?.action(for: activeAdapter)
            return Installed(id: id,
                             name: package.displayName ?? id,
                             icon: action?.icon(for: CGSize(width: 24, height: 24))
                                 ?? package.icon(for: CGSize(width: 24, height: 24)),
                             badge: action?.badgeText ?? "",
                             isOn: !disabled.contains(id),
                             hasOptions: package.hasOptionsPage,
                             needsRestart: needsRestart.contains(id))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Downloads the extension shown on a Chrome Web Store or Firefox Add-ons page. Only ever called because
    /// the user asked to install it; no cookies are sent or kept.
    public func download(from page: URL) async throws -> (data: Data, sourceID: String) {
        guard let source = ExtensionPackage.storeSource(for: page) else { throw ExtensionPackage.Failure.notAPackage }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: source.download)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return (data, source.id)
    }

    /// Unpacks and checks a package without installing it.
    public func prepare(_ data: Data, sourceID: String?) async throws -> Pending {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("veilryn-extension-\(UUID().uuidString)", isDirectory: true)
        do {
            var manifest = try ExtensionPackage.unpack(data, to: folder)
            try StoreSignatures.verify(folder: folder, storeID: sourceID)
            // Verified as packaged; now rewrite the manifest where WebKit needs it.
            manifest = try ExtensionPackage.adaptManifest(in: folder)
            let checked = try await WKWebExtension(resourceBaseURL: folder)
            return Pending(id: ExtensionPackage.extensionID(manifest: manifest, sourceID: sourceID),
                           name: checked.displayName ?? "Extension",
                           permissionSummary: Self.summary(of: checked),
                           folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Installs a prepared extension and starts it, or updates an installed one (keeping its data).
    /// Returns false when the extension already ran in this launch: the new version is staged and replaces it at
    /// the next launch.
    @discardableResult
    public func install(_ pending: Pending) async throws -> Bool {
        let fileManager = FileManager.default
        if loadedThisLaunch.contains(pending.id) {
            try fileManager.createDirectory(at: Self.pendingDirectory, withIntermediateDirectories: true)
            let staged = Self.pendingDirectory.appendingPathComponent(pending.id, isDirectory: true)
            try? fileManager.removeItem(at: staged)
            try fileManager.moveItem(at: pending.folder, to: staged)
            disabled.remove(pending.id)
            needsRestart.insert(pending.id)
            return false
        }
        let target = Self.directory.appendingPathComponent(pending.id, isDirectory: true)
        try fileManager.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try? fileManager.removeItem(at: target)
        try fileManager.moveItem(at: pending.folder, to: target)
        do {
            let package = try await WKWebExtension(resourceBaseURL: target)
            disabled.remove(pending.id)
            try load(package, id: pending.id)
            packages[pending.id] = package
        } catch {
            try? fileManager.removeItem(at: target)
            throw error
        }
        return true
    }

    /// Drops a prepared extension the user didn't install.
    public func discard(_ pending: Pending) {
        try? FileManager.default.removeItem(at: pending.folder)
    }

    /// Removes an extension, its files and the data it stored.
    public func remove(id: String) async {
        // Unload first, then delete its storage; session storage ends with the unload.
        let types: Set<WKWebExtension.DataType> = [.local, .synchronized]
        if let context = context(for: id) {
            try? controller.unload(context)
            if let record = await controller.dataRecord(ofTypes: types, for: context) {
                await controller.removeData(ofTypes: types, from: [record])
            }
        } else {
            let records = await controller.dataRecords(ofTypes: types).filter { $0.uniqueIdentifier == id }
            if !records.isEmpty { await controller.removeData(ofTypes: types, from: records) }
        }
        try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(id, isDirectory: true))
        try? FileManager.default.removeItem(at: Self.pendingDirectory.appendingPathComponent(id, isDirectory: true))
        packages[id] = nil
        needsRestart.remove(id)
        disabled.remove(id)
    }

    /// Turns an installed extension on or off. Turning one back on that ran earlier in this launch waits for
    /// the next launch.
    public func setOn(_ on: Bool, id: String) {
        if on {
            disabled.remove(id)
            guard context(for: id) == nil, let package = packages[id] else { return }
            if loadedThisLaunch.contains(id) {
                needsRestart.insert(id)
                return
            }
            do {
                try load(package, id: id)
            } catch {
                log.error("couldn't load extension \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        } else {
            disabled.insert(id)
            needsRestart.remove(id)
            if let context = context(for: id) { try? controller.unload(context) }
        }
    }

    private func context(for id: String) -> WKWebExtensionContext? {
        controller.extensionContexts.first { $0.uniqueIdentifier == id }
    }

    // MARK: Action, popups and extension pages

    /// The view controller extension popups and pages are presented from (the browser's).
    public weak var host: UIViewController?

    /// Runs the extension's toolbar action on the current tab: its popup, or its click handler.
    public func performAction(id: String) {
        context(for: id)?.performAction(for: activeAdapter)
    }

    /// Opens the extension's options page.
    public func openOptions(id: String) {
        guard let context = context(for: id), let url = context.optionsPageURL else { return }
        showPage(url, of: context)
    }

    /// Extension pages load only in web views made from their context's configuration, never in a tab's;
    /// they open in a sheet.
    private func showPage(_ url: URL, of context: WKWebExtensionContext) {
        guard let configuration = context.webViewConfiguration else { return }
        let page = ExtensionPageController(url: url, configuration: configuration,
                                           title: context.webExtension.displayName ?? "Extension") { [weak self] url in
            _ = self?.browser?.extensionOpenTab(url: url, active: true)
        }
        present(UINavigationController(rootViewController: page))
    }

    private func present(_ viewController: UIViewController) {
        var top = host
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        top?.present(viewController, animated: true)
    }

    private static func summary(of package: WKWebExtension) -> [String] {
        var lines: [String] = []
        let patterns = package.allRequestedMatchPatterns
        if patterns.contains(where: { $0.matchesAllHosts }) {
            lines.append("Read and change all your data on all websites")
        } else if !patterns.isEmpty {
            let hosts = Set(patterns.compactMap(\.host)).sorted()
            lines.append("Read and change your data on \(hosts.prefix(5).joined(separator: ", "))"
                         + (hosts.count > 5 ? " and \(hosts.count - 5) more" : ""))
        }
        let named: [WKWebExtension.Permission: String] = [
            .tabs: "See your open tabs and their addresses",
            .cookies: "Read and change cookies",
            .webNavigation: "See the pages you visit",
            .declarativeNetRequest: "Block or change network requests",
            .declarativeNetRequestWithHostAccess: "Block or change network requests",
            .clipboardWrite: "Write to the clipboard",
            .nativeMessaging: "Talk to other apps",
        ]
        lines += Set(package.requestedPermissions.compactMap { named[$0] }).sorted()
        return lines
    }

    // MARK: Tabs

    /// Gives a new tab's web view access to extensions. Private tabs get none.
    public func attach(_ configuration: WKWebViewConfiguration, isPrivate: Bool) {
        // Cleared for private tabs too, in case the configuration was copied from a normal tab's.
        configuration.webExtensionController = isPrivate ? nil : controller
    }

    public func didOpen(_ tab: ExtensionBrowserTab) {
        controller.didOpenTab(adapter(for: tab))
    }

    public func didClose(_ tab: ExtensionBrowserTab) {
        // Feed the sessions shim before the adapter goes away.
        if let url = tab.extensionURL, url.isFileURL == false {
            var entry: [String: Any] = [
                "url": url.absoluteString,
                "title": tab.extensionTitle ?? url.host ?? "",
                "lastModified": ISO8601DateFormatter().string(from: Date()),
            ]
            if let host = url.host { entry["host"] = host }
            var list = recentlyClosed
            list.insert(entry, at: 0)
            recentlyClosed = list
        }
        guard let adapter = adapters.removeValue(forKey: ObjectIdentifier(tab)) else { return }
        controller.didCloseTab(adapter, windowIsClosing: false)
    }

    public func didActivate(_ tab: ExtensionBrowserTab, previous: ExtensionBrowserTab?) {
        controller.didActivateTab(adapter(for: tab), previousActiveTab: previous.flatMap { adapters[ObjectIdentifier($0)] })
    }

    public func didChange(_ tab: ExtensionBrowserTab) {
        guard let adapter = adapters[ObjectIdentifier(tab)] else { return }
        controller.didChangeTabProperties([.URL, .title, .loading], for: adapter)
    }

    fileprivate func adapter(for tab: ExtensionBrowserTab) -> TabAdapter {
        if let existing = adapters[ObjectIdentifier(tab)] { return existing }
        let adapter = TabAdapter(tab: tab, owner: self)
        adapters[ObjectIdentifier(tab)] = adapter
        return adapter
    }

    fileprivate var tabAdapters: [TabAdapter] {
        (browser?.extensionTabs ?? []).map(adapter(for:))
    }

    fileprivate var activeAdapter: TabAdapter? {
        browser?.extensionActiveTab.map(adapter(for:))
    }

    // MARK: WKWebExtensionControllerDelegate

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        [window]
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       presentActionPopup action: WKWebExtension.Action,
                                       for context: WKWebExtensionContext,
                                       completionHandler: @escaping ((any Error)?) -> Void) {
        guard let popup = action.popupViewController else {
            return completionHandler(ExtensionPackage.Failure.unsupported("a popup"))
        }
        popup.modalPresentationStyle = .pageSheet
        popup.sheetPresentationController?.detents = [.medium(), .large()]
        popup.sheetPresentationController?.prefersGrabberVisible = true
        present(popup)
        completionHandler(nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       openOptionsPageFor extensionContext: WKWebExtensionContext,
                                       completionHandler: @escaping ((any Error)?) -> Void) {
        if let url = extensionContext.optionsPageURL { showPage(url, of: extensionContext) }
        completionHandler(nil)
    }

    public func webExtensionController(_ controller: WKWebExtensionController,
                                       openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                       for extensionContext: WKWebExtensionContext,
                                       completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        // An extension's own page (a dashboard, a welcome page) can't load in a tab: it opens in a sheet.
        if let url = configuration.url, let owner = controller.extensionContext(for: url) {
            showPage(url, of: owner)
            return completionHandler(nil, nil)
        }
        guard let tab = browser?.extensionOpenTab(url: configuration.url, active: configuration.shouldBeActive) else {
            return completionHandler(nil, nil)
        }
        completionHandler(adapter(for: tab), nil)
    }
}

// MARK: - Adapters

@available(iOS 18.4, *)
@MainActor
private final class TabAdapter: NSObject, WKWebExtensionTab {
    weak var tab: ExtensionBrowserTab?
    unowned let owner: VeilrynExtensions

    init(tab: ExtensionBrowserTab, owner: VeilrynExtensions) {
        self.tab = tab
        self.owner = owner
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { owner.windowAdapter }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { tab?.extensionWebView }
    func title(for context: WKWebExtensionContext) -> String? { tab?.extensionTitle }
    func url(for context: WKWebExtensionContext) -> URL? { tab?.extensionURL }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !(tab?.extensionWebView?.isLoading ?? false) }
    func isSelected(for context: WKWebExtensionContext) -> Bool { owner.activeAdapter === self }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        owner.tabAdapters.firstIndex { $0 === self } ?? 0
    }

    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let tab { owner.browser?.extensionSelect(tab) }
        completionHandler(nil)
    }

    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let tab { owner.browser?.extensionClose(tab) }
        completionHandler(nil)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.extensionLoad(url)
        completionHandler(nil)
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.extensionReload()
        completionHandler(nil)
    }

    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.extensionGoBack()
        completionHandler(nil)
    }

    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.extensionGoForward()
        completionHandler(nil)
    }

    // MARK: browser.tabs.* breadth (WebKit serves only what the adapter answers)

    func size(for context: WKWebExtensionContext) -> CGSize {
        tab?.extensionWebView?.bounds.size ?? .zero
    }

    func zoomFactor(for context: WKWebExtensionContext) -> Double {
        Double(tab?.extensionWebView?.pageZoom ?? 1)
    }

    func setZoomFactor(_ zoomFactor: Double, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.extensionWebView?.pageZoom = zoomFactor
        completionHandler(nil)
    }

    func isMuted(for context: WKWebExtensionContext) -> Bool {
        tab?.extensionIsMuted ?? false
    }

    func setMuted(_ muted: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.extensionSetMuted(muted)
        completionHandler(nil)
    }

    func isPlayingAudio(for context: WKWebExtensionContext) -> Bool {
        tab?.extensionIsPlayingAudio ?? false
    }

    func pendingURL(for context: WKWebExtensionContext) -> URL? {
        // No separate pending-URL state; the committed URL is the best answer.
        tab?.extensionURL
    }

    func isPinned(for context: WKWebExtensionContext) -> Bool { false }

    func setPinned(_ pinned: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        // Veilryn has no pinned-tab state yet; accept silently so tabs.pin/reload(discarded) behaves.
        completionHandler(nil)
    }

    func isReaderModeActive(for context: WKWebExtensionContext) -> Bool { false }
    func isReaderModeAvailable(for context: WKWebExtensionContext) -> Bool { false }

    func setReaderModeActive(_ active: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        completionHandler(nil)
    }

    func setSelected(_ selected: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard selected, let tab else { return completionHandler(nil) }
        owner.browser?.extensionSelect(tab)
        completionHandler(nil)
    }

    func duplicate(using configuration: WKWebExtension.TabConfiguration, for context: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        guard let url = tab?.extensionURL, let newTab = owner.browser?.extensionOpenTab(url: url, active: configuration.shouldBeActive) else {
            return completionHandler(nil, nil)
        }
        completionHandler(owner.adapter(for: newTab), nil)
    }

    func takeSnapshot(using configuration: WKSnapshotConfiguration?, for context: WKWebExtensionContext, completionHandler: @escaping (UIImage?, (any Error)?) -> Void) {
        guard let webView = tab?.extensionWebView else {
            return completionHandler(nil, nil)
        }
        webView.takeSnapshot(with: configuration) { image, error in
            completionHandler(image, error)
        }
    }

    func detectWebpageLocale(for context: WKWebExtensionContext, completionHandler: @escaping (String?, (any Error)?) -> Void) {
        tab?.extensionWebView?.evaluateJavaScript("navigator.language") { result, _ in
            completionHandler(result as? String, nil)
        }
    }
}

@available(iOS 18.4, *)
@MainActor
private final class WindowAdapter: NSObject, WKWebExtensionWindow {
    unowned let owner: VeilrynExtensions

    init(owner: VeilrynExtensions) { self.owner = owner }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { owner.tabAdapters }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { owner.activeAdapter }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
}

@available(iOS 18.4, *)
extension VeilrynExtensions {
    fileprivate var windowAdapter: WindowAdapter { window }
}
