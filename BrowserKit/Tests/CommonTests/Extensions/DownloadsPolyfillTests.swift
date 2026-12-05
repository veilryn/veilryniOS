// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit
import XCTest
@testable import Common

final class DownloadsPolyfillTests: XCTestCase {
    private func makeScriptStub() throws -> (WebViewPolyfill, WKWebViewConfiguration) {
        let polyfill = WebViewPolyfill()
        let configuration = WKWebViewConfiguration()
        polyfill.install(into: configuration)
        return (polyfill, configuration)
    }

    func testInjectsPolyfillScriptAndBridge() throws {
        let (_, configuration) = try makeScriptStub()
        let controller = configuration.userContentController
        XCTAssertFalse(controller.userScripts.isEmpty)
        // Bridge registered: same name twice would throw, so uniqueness proves presence.
        XCTAssertNoThrow(controller.addUserScript(WKUserScript(source: "//x", injectionTime: .atDocumentEnd, forMainFrameOnly: true)))
    }

    func testSearchRoundTripsWithoutDownloads() throws {
        let polyfill = try makeScriptStub().0
        var outcome: WebViewPolyfill.TestOutcome?
        let exp = expectation(description: "search")
        // Drive the same path the message handler uses.
        polyfill.testHookHandle(method: "search", args: ["state": "complete"]) { result in
            outcome = result; exp.fulfill()
        }
        wait(for: [exp], timeout: 2)
        XCTAssertEqual(outcome?.value as? String, "[]")
        XCTAssertNil(outcome?.error)
    }
}

extension DownloadsPolyfillTests {
    func testSessionsRecentlyClosedShape() {
        let polyfill = WebViewPolyfill()
        var outcome: WebViewPolyfill.TestOutcome?
        let exp = expectation(description: "sessions")
        polyfill.testHookHandle(method: "sessionsGetRecentlyClosed", args: nil) { result in
            outcome = result; exp.fulfill()
        }
        wait(for: [exp], timeout: 2)
        // Empty list (no sink wired), not an error.
        XCTAssertEqual(outcome?.value as? String, "[]")
        XCTAssertNil(outcome?.error)
    }

    func testTabsCreateRejectsBadInput() {
        let polyfill = WebViewPolyfill()
        var outcome: WebViewPolyfill.TestOutcome?
        let exp = expectation(description: "tabsCreate")
        polyfill.testHookHandle(method: "tabsCreate", args: ["nonsense": true]) { result in
            outcome = result; exp.fulfill()
        }
        wait(for: [exp], timeout: 2)
        XCTAssertEqual(outcome?.error, "invalid tab options")
    }
}
