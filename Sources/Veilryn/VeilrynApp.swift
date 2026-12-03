import SwiftUI

@main
struct VeilrynApp: App {
    @AppStorage("veilryn.accent") private var accentName = VeilAccent.silver.rawValue

    init() {
        VeilFont.register()
    }

    var body: some Scene {
        WindowGroup {
            let accent = VeilAccent(rawValue: accentName) ?? .silver
            ContentView(accentName: $accentName)
                .environment(\.veilAccent, accent)
                .tint(accent.strong)
                .preferredColorScheme(.dark)
        }
    }
}
