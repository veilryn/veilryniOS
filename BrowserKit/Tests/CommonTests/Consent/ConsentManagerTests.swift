// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit
import XCTest
@testable import Common

/// End to end in a real web view: the bundled engine and rules answer a page
/// built like begadi.com's banner (two category switches and an accept button).
@MainActor
final class ConsentManagerTests: XCTestCase {
    private let suite = "ConsentManagerTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    private let page = """
    <!DOCTYPE html><html><body>
    <div class="amgdprcookie-bar-container">Cookies
      <input type="checkbox" id="switch-box-1" checked>
      <input type="checkbox" id="switch-box-2" checked>
      <button id="btn-cookie-allow" onclick="
        document.title = 'saved ' + document.getElementById('switch-box-1').checked
          + ' ' + document.getElementById('switch-box-2').checked;
        this.parentNode.remove();">Save</button>
    </div></body></html>
    """

    private func load(_ manager: ConsentManager, html: String? = nil) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let url = URL(string: "https://consent.example.com/")!
        manager.attach(configuration.userContentController)
        manager.prepare(configuration.userContentController, for: url)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        webView.loadHTMLString(html ?? page, baseURL: url)
        return webView
    }

    private func wait(seconds: Double, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
    }

    func testRejectsOptionalCategoriesAndSaves() async throws {
        let manager = ConsentManager(defaults: defaults)
        let webView = load(manager)
        try await wait(seconds: 15) { manager.state(for: webView) == .handled }
        XCTAssertEqual(webView.title, "saved false false")
        XCTAssertEqual(manager.state(for: webView), .handled)
    }

    func testKeepsAnAcceptedCategory() async throws {
        let manager = ConsentManager(defaults: defaults)
        manager.accepted = ["analytics"]
        let webView = load(manager)
        try await wait(seconds: 15) { webView.title?.hasPrefix("saved") == true }
        // Switch 1 is advertising (F), switch 2 analytics (B).
        XCTAssertEqual(webView.title, "saved false true")
    }

    func testSiteSwitchOffLeavesTheBannerAlone() async throws {
        let manager = ConsentManager(defaults: defaults)
        manager.setSite("consent.example.com", on: false, isPrivate: false)
        let webView = load(manager)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(webView.title, "")
        XCTAssertNil(manager.state(for: webView))
    }

    func testPrivateSiteChoiceIsNotSaved() {
        let manager = ConsentManager(defaults: defaults)
        manager.setSite("a.example", on: false, isPrivate: true)
        XCTAssertFalse(manager.isOn(for: "a.example", isPrivate: true))
        XCTAssertTrue(manager.isOn(for: "a.example", isPrivate: false))
        XCTAssertNil(defaults.stringArray(forKey: "veilryn.consent.offSites"))
    }

    func testBrowserWideOffThenOn() async throws {
        let manager = ConsentManager(defaults: defaults)
        manager.isOn = false
        let off = load(manager)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(off.title, "")
        manager.isOn = true
        let on = load(manager)
        try await wait(seconds: 15) { on.title?.hasPrefix("saved") == true }
        XCTAssertEqual(on.title, "saved false false")
    }

    func testSiteTurnedBackOn() async throws {
        let manager = ConsentManager(defaults: defaults)
        manager.setSite("consent.example.com", on: false, isPrivate: false)
        manager.setSite("consent.example.com", on: true, isPrivate: false)
        let webView = load(manager)
        try await wait(seconds: 15) { webView.title?.hasPrefix("saved") == true }
        XCTAssertEqual(webView.title, "saved false false")
    }

    func testAcceptingEverythingKeepsBothSwitches() async throws {
        let manager = ConsentManager(defaults: defaults)
        manager.accepted = Set(ConsentManager.categories.map(\.id))
        let webView = load(manager)
        try await wait(seconds: 15) { webView.title?.hasPrefix("saved") == true }
        XCTAssertEqual(webView.title, "saved true true")
    }

    func testPageWithoutBannerIsNotClaimedHandled() async throws {
        let manager = ConsentManager(defaults: defaults)
        let webView = load(manager, html: "<!DOCTYPE html><html><body><p>No banner here</p></body></html>")
        try await wait(seconds: 20) { manager.state(for: webView) == ConsentManager.State.none }
        XCTAssertEqual(manager.state(for: webView), ConsentManager.State.none)
    }

    func testPreparingKeepsOtherScripts() {
        let manager = ConsentManager(defaults: defaults)
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: "browser()", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let url = URL(string: "https://example.com/")
        manager.prepare(controller, for: url)
        manager.prepare(controller, for: url)
        XCTAssertEqual(controller.userScripts.count, 2)
        manager.isOn = false
        manager.prepare(controller, for: url)
        XCTAssertEqual(controller.userScripts.map(\.source), ["browser()"])
    }
}
