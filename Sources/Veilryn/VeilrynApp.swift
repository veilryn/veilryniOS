import SwiftUI

@main
struct VeilrynApp: App {
    @AppStorage("veilryn.accent") private var accentName = VeilAccent.silver.rawValue
    // Owned here so it's created once (a view's @State initialiser can run repeatedly).
    @State private var browser = BrowserModel()

    init() {
        VeilFont.register()
    }

    var body: some Scene {
        WindowGroup {
            let accent = VeilAccent(rawValue: accentName) ?? .silver
            ContentView(browser: browser, accentName: $accentName)
                .environment(\.veilAccent, accent)
                .tint(accent.strong)
                .preferredColorScheme(.dark)
        }
    }
}
