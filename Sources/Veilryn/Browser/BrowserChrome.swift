import SwiftUI

/// Bottom chrome: load progress, the address bar (while a page is open)
/// and the toolbar. At the bottom so it stays within thumb reach.
struct BrowserChrome: View {
    var browser: BrowserModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(LineColor.of(contrast)).frame(height: 1)
                ProgressLine(progress: browser.progress, active: browser.isLoading && !browser.showingStart)
            }
            .frame(height: 2, alignment: .top)

            if !browser.showingStart {
                AddressBar(browser: browser)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .transition(.opacity)
            }

            HStack {
                ToolbarButton(systemName: "chevron.backward", label: "Back", enabled: browser.canGoBack) {
                    browser.goBack()
                }
                Spacer()
                ToolbarButton(systemName: "chevron.forward", label: "Forward", enabled: browser.canGoForward) {
                    browser.goForward()
                }
                Spacer()
                ToolbarButton(systemName: "square.on.square", label: "Tabs", enabled: false) {}
                Spacer()
                ToolbarButton(systemName: "line.3.horizontal", label: "Menu", enabled: false) {}
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity)
        .background(Veil.bgToolbar.ignoresSafeArea(edges: .bottom))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

// MARK: - Progress

/// Thin accent line along the top of the chrome while a page loads.
private struct ProgressLine: View {
    var progress: Double
    var active: Bool
    @Environment(\.veilAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(accent.strong)
                .frame(width: geo.size.width * max(0.05, progress), height: 2)
                .veilGlow(accent.strong, intensity: 0.8)
                .opacity(active ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: active)
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

// MARK: - Address bar

/// Shows the site's host while browsing; tap to edit the full address.
private struct AddressBar: View {
    var browser: BrowserModel
    @Environment(\.veilAccent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var editing: Bool
    @State private var text = ""
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 44

    private var shownURL: URL? { browser.url ?? browser.error?.url }

    private var displayHost: String {
        guard let host = shownURL?.host else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private var isSecure: Bool { shownURL?.scheme?.lowercased() == "https" }

    var body: some View {
        HStack(spacing: 8) {
            if !editing {
                Image(systemName: isSecure ? "lock.fill" : "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(isSecure ? Veil.textSecondary : accent.strong)
                    .accessibilityLabel(isSecure ? "Secure connection" : "Not secure")
            }

            AddressTextField(text: $text, prompt: "Search or enter address")
                .multilineTextAlignment(editing ? .leading : .center)
                .focused($editing)
                .onSubmit {
                    browser.open(text)
                    editing = false
                }

            if editing {
                if !text.isEmpty { ClearButton { text = "" } }
                Button("Cancel") { editing = false }
                    .veilFont(15, .medium, relativeTo: .body)
                    .foregroundStyle(accent.strong)
            } else {
                Button(action: browser.reloadOrStop) {
                    Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Veil.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(browser.isLoading ? "Stop loading" : "Reload")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, editing ? 12 : 0)
        .frame(minHeight: height)
        .background(Veil.bgMain, in: ChamferedRectangle())
        .overlay {
            ChamferedRectangle()
                .strokeBorder(editing ? accent.base : LineColor.of(contrast), lineWidth: 1)
        }
        .veilGlow(accent.strong, intensity: editing ? 0.5 : 0)
        .animation(Veil.quick, value: editing)
        .onAppear { text = displayHost }
        .onChange(of: editing) { _, isEditing in
            // Edit the full address; show just the host otherwise.
            text = isEditing ? (shownURL?.absoluteString ?? "") : displayHost
        }
        .onChange(of: shownURL) { _, _ in
            if !editing { text = displayHost }
        }
    }
}

// MARK: - Toolbar button

private struct ToolbarButton: View {
    var systemName: String
    var label: String
    var enabled: Bool
    var action: () -> Void
    @Environment(\.veilAccent) private var accent

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
        }
        .foregroundStyle(enabled ? Veil.textPrimary : Veil.textSecondary.opacity(0.45))
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer {
            Image(systemName: systemName)
            Text(label)
        }
    }
}
