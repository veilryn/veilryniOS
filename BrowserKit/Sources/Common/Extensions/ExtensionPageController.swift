// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import WebKit

/// Shows one of an extension's own pages (options, dashboard, welcome page) in a sheet. Its web view comes from
/// the extension's configuration, as WebKit requires; links to websites leave the sheet and open in a tab.
@available(iOS 18.4, *)
final class ExtensionPageController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let url: URL
    private let webView: WKWebView
    private let openInTab: (URL) -> Void

    init(url: URL, configuration: WKWebViewConfiguration, title: String, openInTab: @escaping (URL) -> Void) {
        self.url = url
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        self.openInTab = openInTab
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isInspectable = true
        webView.frame = view.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(webView)
        webView.load(URLRequest(url: url))
    }

    private func leave(to url: URL) {
        dismiss(animated: true) { [openInTab] in openInTab(url) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let target = navigationAction.request.url,
              ["http", "https"].contains(target.scheme?.lowercased()),
              navigationAction.targetFrame?.isMainFrame != false else {
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        leave(to: target)
    }

    // target="_blank" links and window.open.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let target = navigationAction.request.url { leave(to: target) }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        dismiss(animated: true)
    }
}
