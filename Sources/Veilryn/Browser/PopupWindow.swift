import Observation
import SwiftUI
import WebKit

/// A window a page opened with window.open() after a tap (sign-in
/// windows, payment pages...). Shown as a sheet until tabs exist.
/// Pages can't open windows without a tap (see BrowserModel).
@MainActor
@Observable
final class PopupWindow: NSObject, Identifiable {
    let id = UUID()
    let webView: WKWebView
    private(set) var url: URL?
    private(set) var title: String?

    @ObservationIgnored private weak var owner: BrowserModel?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// WebKit requires the popup to use the configuration it passes in.
    init(configuration: WKWebViewConfiguration, owner: BrowserModel) {
        self.owner = owner
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [
            webView.observe(\.url, options: [.initial, .new]) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.url = wv.url }
            },
            webView.observe(\.title, options: [.initial, .new]) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.title = wv.title }
            },
        ]
    }
}

extension PopupWindow: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        await BrowserModel.policy(for: navigationAction)
    }
}

extension PopupWindow: WKUIDelegate {
    /// The page called window.close().
    func webViewDidClose(_ webView: WKWebView) {
        owner?.closePopup()
    }

    /// A popup opening another window: keep it in this one.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        webView.load(navigationAction.request)
        return nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = await owner?.presentDialog(.alert, message, frame: frame)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        await owner?.presentDialog(.confirm, message, frame: frame) != nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        await owner?.presentDialog(.prompt(defaultText: defaultText ?? ""), prompt, frame: frame)
    }
}

/// The sheet a popup window is shown in.
struct PopupSheet: View {
    var popup: PopupWindow
    var browser: BrowserModel
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.veilAccent) private var accent

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: popup.url?.scheme == "https" ? "lock.fill" : "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(popup.url?.scheme == "https" ? Veil.textSecondary : accent.strong)
                    .accessibilityLabel(popup.url?.scheme == "https" ? "Secure connection" : "Not secure")
                VStack(alignment: .leading, spacing: 2) {
                    Text(popup.title?.isEmpty == false ? popup.title! : "Pop-up window")
                        .veilFont(15, .medium, relativeTo: .headline)
                        .foregroundStyle(Veil.textPrimary)
                        .lineLimit(1)
                    if let host = popup.url?.host {
                        Text(host)
                            .veilFont(12, .regular, relativeTo: .caption)
                            .foregroundStyle(Veil.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button("Done") { browser.closePopup() }
                    .veilFont(15, .semibold, relativeTo: .body)
                    .foregroundStyle(accent.strong)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Veil.bgToolbar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(LineColor.of(contrast)).frame(height: 1)
            }

            WebView(webView: popup.webView)
        }
        .background(Veil.bgPrimary)
        .pageDialogs(browser, active: true)
    }
}
