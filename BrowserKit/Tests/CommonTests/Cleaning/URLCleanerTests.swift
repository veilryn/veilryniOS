// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest
@testable import Common

/// Cases ported from the desktop's `urlclean.rs` tests (ClearURLs' query cases,
/// minus parameters Veilryn protects).
final class URLCleanerTests: XCTestCase {
    private func clean(_ address: String) -> String? {
        let host = URL(string: address)?.host ?? ""
        return URLCleaner.clean(address, host: host).url?.absoluteString
    }

    func testClearURLsQueryCases() {
        let retained = [
            "a%26b=c", "a%23b=c", "a%3Db=c", "a%2Bb=c", "keywords=usb%D7%AA%B4%AE%BF%DA", "q=a+b", "q=a%20b",
            "q=a%2fb", "empty=&bare", "id=1&id=1&b=2&id=3", "?field=value", "=value", "bad%FF=value", "&&",
        ]
        for keep in retained {
            let input = "https://example.com/?utm_source=x&\(keep)"
            let expected = "https://example.com/?\(keep)"
            XCTAssertEqual(clean(input), expected, input)
            XCTAssertNil(clean(expected), expected)
        }
    }

    func testEmptySegmentsAndEncodedNames() {
        XCTAssertEqual(
            clean("https://example.com/?&utm_source=x&utm_medium=y&a=1&&b=2&"),
            "https://example.com/?&a=1&&b=2&"
        )
        XCTAssertEqual(
            clean("https://example.com/?%75tm_source=x&%2575tm_source=y"),
            "https://example.com/?%2575tm_source=y"
        )
    }

    func testFragmentAndPathAreKept() {
        XCTAssertEqual(
            clean("https://example.com/a/b?utm_source=x&q=1#utm_medium=y"),
            "https://example.com/a/b?q=1#utm_medium=y"
        )
        XCTAssertEqual(clean("https://example.com/?fbclid=abc"), "https://example.com/")
        XCTAssertEqual(clean("https://example.com/?fbclid=abc#top"), "https://example.com/#top")
        XCTAssertNil(clean("https://example.com/page#utm_source=x"))
    }

    func testProviderRulesAndExceptions() {
        let result = URLCleaner.clean("https://www.amazon.com/dp/B000?qid=1&tag=aff-20&th=1&keep=1", host: "www.amazon.com")
        XCTAssertEqual(result.url?.absoluteString, "https://www.amazon.com/dp/B000?keep=1")
        XCTAssertEqual(result.removed, ["qid", "tag", "th"])
        // A ClearURLs exception for Amazon review widgets.
        XCTAssertNil(clean("https://www.amazon.com/hz/reviews-render/ajax/x?th=1&qid=2"))
        XCTAssertEqual(clean("https://www.amazon.com/s?k=usb&qid=1"), "https://www.amazon.com/s?k=usb")
    }

    func testSafetyLayerLeavesSignedAndAuthURLsWhole() {
        XCTAssertNil(clean("https://bucket.s3.amazonaws.com/f?X-Amz-Signature=1&utm_source=x"))
        XCTAssertNil(clean("https://example.com/?token=abc==&utm_source=x"))
        XCTAssertNil(clean("https://a.blob.core.windows.net/f?sv=1&sig=2&utm_source=x"))
        XCTAssertNil(clean("https://example.com/oauth/authorize?client_id=1&utm_source=x"))
        XCTAssertNil(clean("https://shop.example/checkout?utm_source=x"))
    }

    func testLocalAndOtherSchemesAreNeverTouched() {
        XCTAssertNil(clean("http://localhost:8080/?utm_source=x"))
        XCTAssertNil(clean("http://192.168.1.4/?utm_source=x"))
        XCTAssertNil(clean("ftp://example.com/?utm_source=x"))
        XCTAssertNil(clean("https://example.com/?q=1&page=2"))
    }

    func testCatalogLoads() {
        // A missing or broken catalog would silently disable cleaning; this catches it.
        XCTAssertEqual(URLCleaner.clean("https://example.com/?fbclid=abc", host: "example.com").removed, ["fbclid"])
    }
}
