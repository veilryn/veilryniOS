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

    public init(close: @escaping () -> Void,
                siteProtections: @escaping () -> Void,
                settings: @escaping () -> Void,
                defaultBrowser: @escaping () -> Void,
                dismissBanner: @escaping () -> Void,
                dataStore: @escaping () -> WKWebsiteDataStore?,
                resetSite: @escaping () -> Void) {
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
