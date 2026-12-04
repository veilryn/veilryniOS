// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit
import XCTest
@testable import Common

@available(iOS 18.4, *)
private final class TestTab: NSObject, WKWebExtensionTab {
    weak var webView: WKWebView?
    weak var window: TestWindow?
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
}

@available(iOS 18.4, *)
private final class TestWindow: NSObject, WKWebExtensionWindow, WKWebExtensionControllerDelegate {
    var tabs: [TestTab] = []
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { tabs.first }
    func webExtensionController(_ controller: WKWebExtensionController,
                                openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }
    func webExtensionController(_ controller: WKWebExtensionController,
                                focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }
}

/// The blocker and consent manager swap their scripts with `replaceUserScripts`, which has to call
/// `removeAllUserScripts`. On macOS that drops web extensions' content scripts for good (Lilo's WebKit gap 24);
/// this checks they still run on iOS after a swap, without running twice.
@available(iOS 18.4, *)
@MainActor
final class ExtensionScriptSwapTests: XCTestCase {
    func testExtensionContentScriptSurvivesScriptSwap() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("swap-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try """
        {"manifest_version":3,"name":"Swap","version":"1.0",
         "host_permissions":["https://swap.example/*"],
         "content_scripts":[{"matches":["https://swap.example/*"],"js":["cs.js"],"run_at":"document_end"}]}
        """.write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "document.title = (document.title || '') + '+ext';"
            .write(to: dir.appendingPathComponent("cs.js"), atomically: true, encoding: .utf8)

        let package = try await WKWebExtension(resourceBaseURL: dir)
        let context = WKWebExtensionContext(for: package)
        for pattern in package.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let window = TestWindow()
        controller.delegate = window
        try controller.load(context)

        let config = WKWebViewConfiguration()
        config.webExtensionController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: config)
        let tab = TestTab()
        tab.webView = webView
        tab.window = window
        window.tabs = [tab]
        controller.didOpenWindow(window)
        controller.didOpenTab(tab)

        func load(_ title: String) async throws -> String? {
            webView.loadHTMLString("<!DOCTYPE html><title>\(title)</title>", baseURL: URL(string: "https://swap.example/")!)
            let end = Date().addingTimeInterval(10)
            while Date() < end && !(webView.title ?? "").contains("+ext") { try await Task.sleep(nanoseconds: 100_000_000) }
            try await Task.sleep(nanoseconds: 300_000_000) // a duplicate copy would add a second "+ext"
            return webView.title
        }

        let first = try await load("a")
        XCTAssertEqual(first, "a+ext", "the content script didn't run before any swap")

        // What the blocker does on each navigation.
        let script = WKUserScript(source: "/*test-marker*/\nwindow.swapped = 1;", injectionTime: .atDocumentStart,
                                  forMainFrameOnly: true)
        config.userContentController.replaceUserScripts(marked: "/*test-marker*/\n", with: [script])
        config.userContentController.replaceUserScripts(marked: "/*test-marker*/\n", with: [script])

        let second = try await load("b")
        XCTAssertEqual(second, "b+ext", "a script swap dropped or duplicated the extension's content script")
    }
}
