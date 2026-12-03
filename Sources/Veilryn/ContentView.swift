import SwiftUI

/// The browser window: the web page, with the start screen over it
/// until a page opens, and the chrome along the bottom.
struct ContentView: View {
    var browser: BrowserModel
    @Binding var accentName: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Veil.bgPrimary.ignoresSafeArea()

            // Hidden until it has a page, so it never flashes white.
            WebView(webView: browser.webView)
                .opacity(browser.showingStart || browser.url == nil ? 0 : 1)
                .accessibilityHidden(browser.showingStart)

            if !browser.showingStart {
                if let error = browser.error {
                    PageNoticeView(
                        systemImage: "exclamationmark.triangle",
                        title: "Can't open this page",
                        host: error.url?.host,
                        message: error.message,
                        buttonTitle: "Try again",
                        action: browser.reloadOrStop
                    )
                    .transition(.opacity)
                } else if browser.waitingForNetwork {
                    PageNoticeView(
                        systemImage: "wifi.slash",
                        title: "You're offline",
                        host: nil,
                        message: "This page will load when you're back online.",
                        buttonTitle: "Stop",
                        action: browser.reloadOrStop
                    )
                    .transition(.opacity)
                }
            }

            if browser.showingStart {
                StartPage(accentName: $accentName, onOpen: browser.open)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Veil.smooth, value: browser.showingStart)
        .animation(reduceMotion ? nil : Veil.smooth, value: browser.waitingForNetwork)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BrowserChrome(browser: browser)
        }
        // While a popup sheet is up, its own copy of this presents dialogs.
        .pageDialogs(browser, active: browser.popup == nil)
        .sheet(item: Binding(get: { browser.popup }, set: { browser.popup = $0 })) { popup in
            PopupSheet(popup: popup, browser: browser)
        }
    }
}

// MARK: - JavaScript alert / confirm / prompt

private struct PageDialogs: ViewModifier {
    var browser: BrowserModel
    var active: Bool
    @State private var promptText = ""

    func body(content: Content) -> some View {
        content
            .alert(
                browser.dialog?.host ?? "",
                isPresented: Binding(
                    get: { active && browser.dialog != nil },
                    set: { shown in if !shown, browser.dialog != nil { browser.answerDialog(nil) } }
                ),
                presenting: browser.dialog
            ) { dialog in
                switch dialog.kind {
                case .alert:
                    Button("OK") { browser.answerDialog("") }
                case .confirm:
                    Button("Cancel", role: .cancel) { browser.answerDialog(nil) }
                    Button("OK") { browser.answerDialog("") }
                case .prompt:
                    TextField("", text: $promptText)
                    Button("Cancel", role: .cancel) { browser.answerDialog(nil) }
                    Button("OK") { browser.answerDialog(promptText) }
                }
            } message: { dialog in
                Text(dialog.message)
            }
            .onChange(of: browser.dialog?.id) { _, _ in
                if case .prompt(let defaultText) = browser.dialog?.kind { promptText = defaultText }
            }
    }
}

extension View {
    func pageDialogs(_ browser: BrowserModel, active: Bool) -> some View {
        modifier(PageDialogs(browser: browser, active: active))
    }
}
