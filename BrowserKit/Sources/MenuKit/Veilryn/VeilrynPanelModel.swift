// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import UIKit
import WebKit

/// Everything the Veilryn panel shows. The app fills it in; the panel holds no browser logic.
public struct VeilrynPanelModel {
    public var sections: [MenuSection] = []
    /// `a11yId`s of the menu elements that become "This site" switches.
    public var switchIDs: [String] = []
    public var siteLabel = "Start page"
    public var host: String?
    public var isSecure = false
    public var trackersBlocked: Int?
    public var trackingProtectionOn = false
    public var popupBlockingOn = true
    public var bannerTitle: String?
    public var bannerSubtitle: String?
    /// The blocker's current filter preset ("basic", "balanced", "strict", "custom").
    public var activePreset: String?
    /// Filter lists are compiled and ready to use.
    public var hasBlockingLists = false
    /// Blocking is on for the current site.
    public var adBlockingOn = false
    /// The browser-wide switch.
    public var adBlockingEverywhere = true
    /// Clean links (tracking parameters) is on.
    public var cleanLinksOn = true
    /// Automatic consent management, browser-wide and for this site.
    public var consentEverywhere = true
    public var consentSiteOn = false
    /// What happened with this page's consent banner.
    public var consentStatus: String?
    /// Optional cookie categories: id, title, and whether the user accepts it.
    public var consentCategories: [(id: String, title: String, accepted: Bool)] = []
    /// Web extensions can run here (iOS 18.4 and later).
    public var extensionsAvailable = false
    /// Installed extensions.
    public var extensions: [VeilrynExtensionItem] = []
    /// The store this page belongs to, when it shows an extension that can be added ("Chrome Web Store").
    public var extensionStore: String?
    /// An install or removal is in progress.
    public var extensionBusy = false

    public init() {}
}

/// An installed extension as the panel shows it.
public struct VeilrynExtensionItem {
    public var id: String
    public var name: String
    public var icon: UIImage?
    /// Its badge on the current tab ("3", "ON"), or empty.
    public var badge: String
    public var isOn: Bool
    public var hasOptions: Bool
    /// A change to it waits for the next launch.
    public var needsRestart: Bool

    public init(id: String, name: String, icon: UIImage?, badge: String, isOn: Bool, hasOptions: Bool,
                needsRestart: Bool) {
        self.id = id
        self.name = name
        self.icon = icon
        self.badge = badge
        self.isOn = isOn
        self.hasOptions = hasOptions
        self.needsRestart = needsRestart
    }
}

public struct VeilrynPanelActions {
    public var close: () -> Void
    public var siteProtections: () -> Void
    public var settings: () -> Void
    public var defaultBrowser: () -> Void
    public var dismissBanner: () -> Void
    public var dataStore: () -> WKWebsiteDataStore?
    /// Clears this site's Veilryn choices (desktop mode, ad-blocking allow-list) and reloads the page.
    public var resetSite: () -> Void
    /// Chooses a filter preset ("basic", "balanced", "strict", "custom") and downloads what it needs.
    public var applyPreset: (String) -> Void
    /// Turns blocking on or off for the current site.
    public var setSiteBlocking: (Bool) -> Void = { _ in }
    /// Turns blocking on or off for the whole browser.
    public var setBlockingEverywhere: (Bool) -> Void = { _ in }
    /// Turns clean links on or off.
    public var setCleanLinks: (Bool) -> Void = { _ in }
    /// Turns consent management on or off for the current site.
    public var setSiteConsent: (Bool) -> Void = { _ in }
    /// Turns consent management on or off for the whole browser.
    public var setConsentEverywhere: (Bool) -> Void = { _ in }
    /// Accepts or rejects an optional cookie category.
    public var setConsentCategory: (String, Bool) -> Void = { _, _ in }
    /// Installs the extension shown on the current store page.
    public var installFromStore: () -> Void = {}
    /// Installs an extension from a .crx, .xpi or .zip file the user picks.
    public var installFromFile: () -> Void = {}
    /// Removes an installed extension and its data.
    public var removeExtension: (String) -> Void = { _ in }
    /// Runs an extension's action on the current tab (opens its popup).
    public var runExtension: (String) -> Void = { _ in }
    /// Opens an extension's options page.
    public var extensionOptions: (String) -> Void = { _ in }
    /// Turns an installed extension on or off.
    public var setExtensionOn: (String, Bool) -> Void = { _, _ in }

    public init(close: @escaping () -> Void,
                siteProtections: @escaping () -> Void,
                settings: @escaping () -> Void,
                defaultBrowser: @escaping () -> Void,
                dismissBanner: @escaping () -> Void,
                dataStore: @escaping () -> WKWebsiteDataStore?,
                resetSite: @escaping () -> Void,
                applyPreset: @escaping (String) -> Void = { _ in }) {
        self.applyPreset = applyPreset
        self.close = close
        self.siteProtections = siteProtections
        self.settings = settings
        self.defaultBrowser = defaultBrowser
        self.dismissBanner = dismissBanner
        self.dataStore = dataStore
        self.resetSite = resetSite
    }
}

public final class VeilrynPanelStore: ObservableObject {
    @Published public var model = VeilrynPanelModel()
    public init() {}
}
