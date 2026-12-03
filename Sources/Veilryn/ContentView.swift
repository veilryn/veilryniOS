import SwiftUI

/// Mock-up of the browser's start screen. Look only: nothing here loads
/// pages or makes network requests.
struct ContentView: View {
    @Binding var accentName: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            Backdrop()

            ScrollView {
                VStack(spacing: 32) {
                    BrandHeader()
                        .introStep(0, appeared: appeared)
                    AddressField()
                        .introStep(1, appeared: appeared)
                    ShortcutGrid()
                        .introStep(2, appeared: appeared)
                    PreviewCard(accentName: $accentName)
                        .introStep(3, appeared: appeared)
                }
                .padding(.horizontal, 20)
                .padding(.top, 56)
                .padding(.bottom, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomToolbar() }
        .onAppear {
            if reduceMotion { appeared = true } else {
                withAnimation(.easeOut(duration: 0.7)) { appeared = true }
            }
        }
    }
}

// MARK: - Intro motion

private struct IntroStep: ViewModifier {
    var index: Int
    var appeared: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 14)
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.6).delay(0.08 * Double(index)),
                value: appeared
            )
    }
}

private extension View {
    func introStep(_ index: Int, appeared: Bool) -> some View {
        modifier(IntroStep(index: index, appeared: appeared))
    }
}

// MARK: - Line colour (Increase Contrast aware)

private struct LineColor {
    static func of(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? Color(hex: 0x5A5A62) : Veil.border
    }
}

// MARK: - Backdrop

/// Near-black canvas with a faint technical grid, a soft accent bloom
/// behind the logo and a slow scan line (off with Reduce Motion).
private struct Backdrop: View {
    @Environment(\.veilAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Veil.bgPrimary

                RadialGradient(
                    colors: [accent.base.opacity(0.22), .clear],
                    center: UnitPoint(x: 0.5, y: 0.14),
                    startRadius: 0, endRadius: geo.size.width * 0.75
                )
                .animation(Veil.smooth, value: accent)

                Canvas { ctx, size in
                    let step: CGFloat = 32
                    var grid = Path()
                    var x = (size.width.truncatingRemainder(dividingBy: step)) / 2
                    while x < size.width {
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: size.height))
                        x += step
                    }
                    var y: CGFloat = 0
                    while y < size.height {
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        y += step
                    }
                    ctx.stroke(grid, with: .color(Veil.border.opacity(0.45)), lineWidth: 0.5)
                }
                .mask(LinearGradient(
                    colors: [.white, .white.opacity(0.25), .clear],
                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.7)
                ))

                if !reduceMotion {
                    ScanLine(color: accent.strong)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct ScanLine: View {
    var color: Color
    private let period: Double = 9

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: period) / period
                let y = size.height * 0.7 * t
                let fade = sin(.pi * t)  // fades in and out across the sweep
                let trail = CGRect(x: 0, y: y - 48, width: size.width, height: 48)
                ctx.fill(Path(trail), with: .linearGradient(
                    Gradient(colors: [.clear, color.opacity(0.06 * fade)]),
                    startPoint: CGPoint(x: 0, y: trail.minY),
                    endPoint: CGPoint(x: 0, y: trail.maxY)
                ))
                ctx.fill(
                    Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                    with: .color(color.opacity(0.22 * fade))
                )
            }
        }
    }
}

// MARK: - Brand header

private struct BrandHeader: View {
    @Environment(\.veilAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var markWidth: CGFloat = 76
    @State private var breathe = false

    var body: some View {
        VStack(spacing: 18) {
            VeilrynMark()
                .frame(width: markWidth)
                .veilGlow(accent.strong, intensity: breathe ? 1 : 0.55)
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: 3.2).repeatForever(autoreverses: true),
                    value: breathe
                )
                .onAppear { if !reduceMotion { breathe = true } }

            Text("VEILRYN")
                .veilFont(30, .light, relativeTo: .largeTitle)
                .tracking(10)
                .foregroundStyle(Veil.textPrimary)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Veilryn")
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Address field

private struct AddressField: View {
    @Environment(\.veilAccent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var notice: String?
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(focused ? accent.strong : Veil.textSecondary)
                    .accessibilityHidden(true)

                TextField(
                    "Address",
                    text: $text,
                    prompt: Text("Search or enter address").foregroundStyle(Veil.textSecondary)
                )
                .veilFont(16, .regular, relativeTo: .body)
                .foregroundStyle(Veil.textPrimary)
                .focused($focused)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)

                if !text.isEmpty {
                    Button {
                        text = ""
                        notice = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Veil.textSecondary)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Clear")
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: minHeight)
            .background(Veil.bgPanel, in: ChamferedRectangle())
            .overlay {
                ChamferedRectangle()
                    .strokeBorder(focused ? accent.base : LineColor.of(contrast), lineWidth: 1)
            }
            // Accent underline, like the selected tab on desktop; it
            // draws out from the left when the field is focused.
            .overlay(alignment: .bottomLeading) {
                GeometryReader { geo in
                    Rectangle()
                        .fill(accent.strong)
                        .frame(width: focused ? geo.size.width - Veil.chamfer : 0, height: 2)
                        .offset(x: Veil.chamfer, y: geo.size.height - 2)
                        .veilGlow(accent.strong, intensity: focused ? 1 : 0)
                }
                .allowsHitTesting(false)
            }
            .contentShape(ChamferedRectangle())
            .onTapGesture { focused = true }
            .animation(Veil.smooth, value: focused)
            .animation(Veil.quick, value: text.isEmpty)

            if let notice {
                Label(notice, systemImage: "info.circle")
                    .veilFont(13, .regular, relativeTo: .footnote)
                    .foregroundStyle(Veil.textSecondary)
                    .transition(.opacity)
            }
        }
    }

    private func submit() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let message = "Browsing isn't built yet. Nothing was loaded."
        withAnimation(Veil.quick) { notice = message }
        AccessibilityNotification.Announcement(message).post()
    }
}

// MARK: - Shortcut tiles

private struct ShortcutGrid: View {
    @ScaledMetric(relativeTo: .body) private var tileMin: CGFloat = 72

    private let items: [(icon: String, title: String)] = [
        ("bookmark", "Bookmarks"),
        ("clock.arrow.circlepath", "History"),
        ("arrow.down.circle", "Downloads"),
        ("eye.slash", "Private Tab"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Quick access")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileMin), spacing: 12)], spacing: 16) {
                ForEach(items, id: \.title) { item in
                    Button {} label: {
                        VStack(spacing: 8) {
                            Image(systemName: item.icon)
                                .font(.title3)
                                .frame(width: 56, height: 56)
                            Text(item.title)
                                .veilFont(12, .medium, relativeTo: .caption)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(TileButtonStyle())
                    .accessibilityHint("Not available in this preview.")
                }
            }
        }
    }
}

private struct TileButtonStyle: ButtonStyle {
    @Environment(\.veilAccent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(pressed ? Veil.textPrimary : Veil.textSecondary)
            .background(alignment: .top) {
                ChamferedRectangle()
                    .fill(pressed ? Veil.bgElevated : Veil.bgPanel)
                    .overlay {
                        ChamferedRectangle()
                            .strokeBorder(pressed ? accent.base : LineColor.of(contrast), lineWidth: 1)
                    }
                    .frame(width: 56, height: 56)
                    .veilGlow(accent.strong, intensity: pressed ? 0.8 : 0)
            }
            .scaleEffect(pressed ? 0.96 : 1)
            .animation(Veil.quick, value: pressed)
    }
}

// MARK: - Preview card with accent presets

private struct PreviewCard: View {
    @Binding var accentName: String
    @Environment(\.veilAccent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel("Preview")
            Text("This screen previews the Veilryn look on iPhone. Browsing isn't built yet.")
                .veilFont(15, .regular, relativeTo: .body)
                .foregroundStyle(Veil.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle().fill(LineColor.of(contrast)).frame(height: 1)

            SectionLabel("Accent")
            HStack(spacing: 4) {
                ForEach(VeilAccent.allCases) { option in
                    AccentSwatch(option: option, selected: option == accent) {
                        withAnimation(Veil.smooth) { accentName = option.rawValue }
                    }
                }
            }
            Text(accent.displayName)
                .veilFont(13, .medium, relativeTo: .footnote)
                .foregroundStyle(accent.strong)
                .accessibilityHidden(true)
        }
        .padding(18)
        .background(Veil.bgPanel.opacity(0.85), in: ChamferedRectangle(cut: 12))
        .overlay { ChamferedRectangle(cut: 12).strokeBorder(LineColor.of(contrast), lineWidth: 1) }
    }
}

private struct AccentSwatch: View {
    var option: VeilAccent
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                ChamferedRectangle(cut: 5)
                    .fill(option.base)
                    .frame(width: 26, height: 26)
                if selected {
                    ChamferedRectangle(cut: 7)
                        .strokeBorder(option.strong, lineWidth: 1.5)
                        .frame(width: 36, height: 36)
                        .veilGlow(option.strong, intensity: 0.8)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Veil.bgMain)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(option.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SectionLabel: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .veilFont(11, .semibold, relativeTo: .caption2)
            .tracking(2.5)
            .foregroundStyle(Veil.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Bottom toolbar (mock)

private struct BottomToolbar: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack {
            ToolbarIcon(systemName: "chevron.backward", label: "Back")
            Spacer()
            ToolbarIcon(systemName: "chevron.forward", label: "Forward")
            Spacer()
            ToolbarIcon(systemName: "square.on.square", label: "Tabs")
            Spacer()
            ToolbarIcon(systemName: "line.3.horizontal", label: "Menu")
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background {
            Veil.bgToolbar
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    Rectangle().fill(LineColor.of(contrast)).frame(height: 1)
                }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

private struct ToolbarIcon: View {
    var systemName: String
    var label: String

    var body: some View {
        Button {} label: {
            Image(systemName: systemName)
                .font(.body.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
        }
        .foregroundStyle(Veil.textSecondary)
        .disabled(true)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer {
            Image(systemName: systemName)
            Text(label)
        }
    }
}
