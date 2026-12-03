import SwiftUI
import WebKit

/// Hosts the model's WKWebView. The model owns it, so the page and its
/// history survive SwiftUI redraws and the start screen covering it.
struct WebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
