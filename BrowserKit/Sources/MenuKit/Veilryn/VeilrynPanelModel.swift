// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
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

    public init() {}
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
