// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import MenuKit
import Redux
import Shared
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

/// Veilryn: the main menu is the all-in-one panel (`MenuKit/Veilryn`). This controller only feeds it
/// from Redux and sends the user's choices back as the same `MainMenuAction`s Firefox's menu used.
class MainMenuViewController: UIViewController,
                              UIAdaptivePresentationControllerDelegate,
                              Themeable,
                              StoreSubscriber,
                              UIDocumentPickerDelegate {
    typealias SubscriberStateType = MainMenuState

    var notificationCenter: NotificationProtocol
    var themeManager: ThemeManager
    var themeListenerCancellable: Any?
    weak var coordinator: MainMenuCoordinator?

    private let windowUUID: WindowUUID
    private let profile: Profile
    private let logger: Logger
    private var menuState: MainMenuState
    private let panelStore = VeilrynPanelStore()
    private var extensionBusy = false

    var currentWindowUUID: UUID? { return windowUUID }

    init(
        windowUUID: WindowUUID,
        profile: Profile,
        notificationCenter: NotificationProtocol = NotificationCenter.default,
        themeManager: ThemeManager = AppContainer.shared.resolve(),
        logger: Logger = DefaultLogger.shared
    ) {
        self.windowUUID = windowUUID
        self.profile = profile
        self.notificationCenter = notificationCenter
        self.themeManager = themeManager
        self.logger = logger
        self.menuState = MainMenuState(windowUUID: windowUUID)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        (navigationController?.presentationController ?? presentationController)?.delegate = self
        setupPanel()
        subscribeToRedux()
        listenForThemeChanges(withNotificationCenter: notificationCenter)
        applyTheme()
        send(.viewDidLoad)
    }

    deinit {
        guard Thread.isMainThread else {
            assertionFailure("The view controller was not deallocated on the main thread. Redux was not cleaned up.")
            return
        }
        MainActor.assumeIsolated {
            unsubscribeFromRedux()
        }
    }

    private func setupPanel() {
        var actions = VeilrynPanelActions(
            close: { [weak self] in self?.send(.tapCloseMenu) },
            siteProtections: { [weak self] in self?.navigate(to: .siteProtections) },
            settings: { [weak self] in self?.navigate(to: .settings) },
            defaultBrowser: { [weak self] in self?.navigate(to: .defaultBrowser) },
            dismissBanner: { [weak self] in
                self?.profile.prefs.setBool(true, forKey: PrefsKeys.defaultBrowserBannerShown)
                self?.updatePanel()
            },
            dataStore: { [weak self] in self?.selectedTab?.webView?.configuration.websiteDataStore },
            resetSite: { [weak self] in self?.resetSite() },
            applyPreset: { [weak self] name in
                guard let preset = VeilrynBlocker.Preset(rawValue: name) else { return }
                Task { @MainActor in
                    await VeilrynBlocker.shared.apply(preset: preset)
                    self?.updatePanel()
                }
            }
        )
        actions.setSiteBlocking = { [weak self] on in
            guard let host = self?.selectedTab?.webView?.url?.host else { return }
            VeilrynBlocker.shared.setSiteBlocking(host, on: on)
            self?.selectedTab?.reload()
            self?.updatePanel()
        }
        actions.setBlockingEverywhere = { [weak self] on in
            VeilrynBlocker.shared.blockingOn = on
            // The selected tab picks up the change on reload; other tabs at their next load.
            self?.selectedTab?.reload()
            self?.updatePanel()
        }
        actions.setCleanLinks = { [weak self] on in
            URLCleaner.isOn = on
            self?.updatePanel()
        }
        actions.setSiteConsent = { [weak self] on in
            guard let tab = self?.selectedTab, let host = tab.webView?.url?.host else { return }
            ConsentManager.shared.setSite(host, on: on, isPrivate: tab.isPrivate)
            tab.reload()
            self?.updatePanel()
        }
        actions.setConsentEverywhere = { [weak self] on in
            ConsentManager.shared.isOn = on
            self?.selectedTab?.reload()
            self?.updatePanel()
        }
        actions.setConsentCategory = { [weak self] id, accept in
            if accept {
                ConsentManager.shared.accepted.insert(id)
            } else {
                ConsentManager.shared.accepted.remove(id)
            }
            // Applies from the next page load; a banner already answered stays answered.
            self?.updatePanel()
        }
        actions.installFromStore = { [weak self] in
            guard #available(iOS 18.4, *), let page = self?.selectedTab?.webView?.url else { return }
            self?.installExtension {
                let package = try await VeilrynExtensions.shared.download(from: page)
                return (package.data, package.sourceID)
            }
        }
        actions.installFromFile = { [weak self] in
            let types = [UTType.zip] + ["crx", "xpi"].compactMap { UTType(filenameExtension: $0) }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
            picker.delegate = self
            self?.present(picker, animated: true)
        }
        actions.removeExtension = { [weak self] id in
            guard #available(iOS 18.4, *), let self else { return }
            extensionBusy = true
            updatePanel()
            Task { @MainActor in
                await VeilrynExtensions.shared.remove(id: id)
                self.extensionBusy = false
                self.updatePanel()
            }
        }
        actions.runExtension = { id in
            guard #available(iOS 18.4, *) else { return }
            VeilrynExtensions.shared.performAction(id: id)
        }
        actions.extensionOptions = { id in
            guard #available(iOS 18.4, *) else { return }
            VeilrynExtensions.shared.openOptions(id: id)
        }
        actions.setExtensionOn = { [weak self] id, on in
            guard #available(iOS 18.4, *) else { return }
            VeilrynExtensions.shared.setOn(on, id: id)
            // Pages already open keep what the extension did until they reload.
            self?.selectedTab?.reload()
            self?.updatePanel()
        }
        let host = UIHostingController(rootView: VeilrynPanelView(store: panelStore, actions: actions))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }

    private var selectedTab: Tab? {
        let windowManager: WindowManager = AppContainer.shared.resolve()
        return windowManager.tabManager(for: windowUUID)?.selectedTab
    }

    // MARK: - Panel contents

    @MainActor
    private func updatePanel() {
        var model = VeilrynPanelModel()
        if let tabInfo = menuState.currentTabInfo {
            // Expanded, so every former "More" item is in the panel from the start.
            model.sections = MainMenuConfigurationUtility().generateMenuElements(
                with: tabInfo,
                and: windowUUID,
                isExpanded: true
            )
            if !tabInfo.isHomepage, let url = tabInfo.url, url.isWebPage(includeDataURIs: false), let host = url.host {
                model.host = host
                model.siteLabel = url.baseDomain ?? host
                model.isSecure = url.scheme == "https"
            }
        }
        model.switchIDs = [AccessibilityIdentifiers.MainMenu.desktopSite, AccessibilityIdentifiers.MainMenu.nightMode]
        model.activePreset = VeilrynBlocker.shared.preset.rawValue
        model.hasBlockingLists = VeilrynBlocker.shared.isActive
        model.adBlockingEverywhere = VeilrynBlocker.shared.blockingOn
        model.adBlockingOn = VeilrynBlocker.shared.isOn(for: model.host)
        model.cleanLinksOn = URLCleaner.isOn
        updateConsent(in: &model)
        if #available(iOS 18.4, *) {
            model.extensionsAvailable = true
            model.extensions = VeilrynExtensions.shared.installed.map {
                VeilrynExtensionItem(id: $0.id, name: $0.name, icon: $0.icon, badge: $0.badge, isOn: $0.isOn,
                                     hasOptions: $0.hasOptions, needsRestart: $0.needsRestart)
            }
            model.extensionStore = model.host == nil ? nil
                : selectedTab?.webView?.url.flatMap { ExtensionPackage.storeSource(for: $0)?.store }
            model.extensionBusy = extensionBusy
        }
        model.trackingProtectionOn = menuState.siteProtectionsData.map { $0.state != .off } ?? false
        model.trackersBlocked = model.host == nil ? nil : selectedTab?.contentBlocker?.stats.total
        model.popupBlockingOn = profile.prefs.boolForKey(PrefsKeys.KeyBlockPopups) ?? true
        let bannerDismissed = profile.prefs.boolForKey(PrefsKeys.defaultBrowserBannerShown) ?? false
        if !menuState.isBrowserDefault && !bannerDismissed {
            model.bannerTitle = String(format: .MainMenu.HeaderBanner.Title, AppName.shortName.rawValue)
            model.bannerSubtitle = .MainMenu.HeaderBanner.Subtitle
        }
        panelStore.model = model
    }

    private func updateConsent(in model: inout VeilrynPanelModel) {
        let consent = ConsentManager.shared
        let tab = selectedTab
        model.consentEverywhere = consent.isOn
        model.consentSiteOn = consent.isOn(for: model.host, isPrivate: tab?.isPrivate ?? false)
        model.consentCategories = ConsentManager.categories.map { ($0.id, $0.title, consent.accepted.contains($0.id)) }
        model.consentStatus = switch consent.state(for: tab?.webView) {
        case .searching: "Looking for a banner"
        case .some(.none): "No known banner found"
        case .handled: "Banner answered"
        case .needs: "Needs your choice"
        case .error: "Couldn't answer banner"
        case nil: nil
        }
    }

    // MARK: - Extensions

    /// Gets a package, shows what the extension may do, and installs it only if the user agrees.
    @available(iOS 18.4, *)
    private func installExtension(_ fetch: @escaping @MainActor () async throws -> (Data, String?)) {
        extensionBusy = true
        updatePanel()
        Task { @MainActor in
            defer {
                extensionBusy = false
                updatePanel()
            }
            do {
                let (data, sourceID) = try await fetch()
                let pending = try await VeilrynExtensions.shared.prepare(data, sourceID: sourceID)
                if await confirmInstall(pending) {
                    if try await !VeilrynExtensions.shared.install(pending) {
                        showAlert("Restart Veilryn to finish",
                                  "\(pending.name) is already running. The new version replaces it when Veilryn next starts.")
                    }
                } else {
                    VeilrynExtensions.shared.discard(pending)
                }
            } catch {
                showAlert("Couldn't add the extension", error.localizedDescription)
            }
        }
    }

    @available(iOS 18.4, *)
    private func confirmInstall(_ pending: VeilrynExtensions.Pending) async -> Bool {
        let abilities = pending.permissionSummary.isEmpty ? "It asks for no special access."
            : "It will be able to:\n" + pending.permissionSummary.map { "• \($0)" }.joined(separator: "\n")
        let alert = UIAlertController(
            title: "Add \(pending.name)?",
            message: abilities + "\n\nExtensions can make their own network requests. They don't run in private tabs.",
            preferredStyle: .alert
        )
        return await withCheckedContinuation { continuation in
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "Add", style: .default) { _ in continuation.resume(returning: true) })
            present(alert, animated: true)
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard #available(iOS 18.4, *), let url = urls.first else { return }
        installExtension {
            let data = try Data(contentsOf: url)
            try? FileManager.default.removeItem(at: url) // our copy from the picker
            return (data, nil)
        }
    }

    /// Veilryn: clears this site's desktop-mode, ad-blocking and consent choices, then reloads the page.
    private func resetSite() {
        guard let tab = selectedTab, let url = tab.url, url.isWebPage(includeDataURIs: false) else { return }
        // Veilryn's own switches first, so the reload below picks them up.
        if let host = tab.webView?.url?.host {
            VeilrynBlocker.shared.setSiteBlocking(host, on: true)
            ConsentManager.shared.setSite(host, on: true, isPrivate: tab.isPrivate)
        }
        // Toggling desktop mode off reloads the page itself; otherwise reload here.
        if tab.changedUserAgent {
            tab.toggleChangeUserAgent(originalURL: url)
        } else {
            tab.reload()
        }
        Tab.ChangeUserAgent.updateDomainList(forUrl: url, isChangedUA: false, isPrivate: false)
        Tab.ChangeUserAgent.updateDomainList(forUrl: url, isChangedUA: false, isPrivate: true)
        ContentBlocker.shared.safelist(enable: false, url: url, completion: nil)
        updatePanel()
    }

    // MARK: - Redux

    func subscribeToRedux() {
        store.dispatch(
            ComponentAction(windowUUID: windowUUID,
                            actionType: ComponentActionType.addComponent,
                            component: .mainMenu)
        )
        let uuid = windowUUID
        store.subscribe(self, transform: {
            return $0.select({ appState in
                return MainMenuState(appState: appState, uuid: uuid)
            })
        })
    }

    func unsubscribeFromRedux() {
        store.dispatch(
            ComponentAction(windowUUID: windowUUID,
                            actionType: ComponentActionType.removeComponent,
                            component: .mainMenu)
        )
    }

    func newState(state: MainMenuState) {
        menuState = state
        if let destination = state.navigationDestination {
            coordinator?.navigateTo(destination, animated: true)
            return
        }
        if state.shouldDismiss {
            coordinator?.dismissMenuModal(animated: true)
            return
        }
        updatePanel()
    }

    private func send(_ type: MainMenuActionType) {
        store.dispatch(
            MainMenuAction(windowUUID: windowUUID,
                           actionType: type,
                           currentTabInfo: menuState.currentTabInfo)
        )
    }

    private func navigate(to destination: MainMenuNavigationDestination) {
        store.dispatch(
            MainMenuAction(windowUUID: windowUUID,
                           actionType: MainMenuActionType.tapNavigateToDestination,
                           navigationDestination: MenuNavigationDestination(destination),
                           currentTabInfo: menuState.currentTabInfo,
                           telemetryInfo: TelemetryInfo(isHomepage: menuState.currentTabInfo?.isHomepage ?? false))
        )
    }

    // MARK: - Theme

    func applyTheme() {
        view.backgroundColor = VeilrynColors.bgToolbar
    }

    // MARK: - UIAdaptivePresentationControllerDelegate

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        send(.menuDismissed)
        coordinator?.removeCoordinatorFromParent()
    }
}
