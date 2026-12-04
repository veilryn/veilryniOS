// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import MenuKit
import Redux
import Shared
import SwiftUI
import UIKit
import WebKit

/// Veilryn: the main menu is the all-in-one panel (`MenuKit/Veilryn`). This controller only feeds it
/// from Redux and sends the user's choices back as the same `MainMenuAction`s Firefox's menu used.
class MainMenuViewController: UIViewController,
                              UIAdaptivePresentationControllerDelegate,
                              Themeable,
                              StoreSubscriber {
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

    /// Veilryn: clears this site's desktop-mode choice and ad-blocking allow-list, then reloads the page.
    private func resetSite() {
        guard let tab = selectedTab, let url = tab.url, url.isWebPage(includeDataURIs: false) else { return }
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
