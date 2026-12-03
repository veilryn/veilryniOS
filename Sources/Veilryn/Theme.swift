import SwiftUI

// Veilryn design tokens, taken from the desktop theme
// (branding/firefox/content/veilryn-chrome.css, section 1).
// Keep the values in sync with that file.
enum Veil {
    // Palette (monochrome default)
    static let bgMain      = Color(hex: 0x000000)
    static let bgPrimary   = Color(hex: 0x0A0A0B)
    static let bgToolbar   = Color(hex: 0x101012)
    static let bgPanel     = Color(hex: 0x141416)
    static let bgElevated  = Color(hex: 0x1C1C1F)
    static let border      = Color(hex: 0x29292E)
    static let graphite    = Color(hex: 0x38383E)
    static let textSecondary = Color(hex: 0xA0A0A5)
    static let textPrimary   = Color(hex: 0xE6E6E8)

    // Logo greys (the V mark in veilryn-chrome.css, section 7b)
    static let markLight = Color(hex: 0xB5B6BB)
    static let markDark  = Color(hex: 0x5A5B61)

    // Shape
    static let radiusSmall: CGFloat = 3
    static let radiusMedium: CGFloat = 5
    static let chamfer: CGFloat = 7

    // Motion: desktop uses 120ms ease-out for interactions.
    static let quick = Animation.easeOut(duration: 0.12)
    static let smooth = Animation.spring(response: 0.45, dampingFraction: 0.9)
}

/// Accent presets, same names and values as the desktop's `veilryn.accent`.
enum VeilAccent: String, CaseIterable, Identifiable {
    case silver, crimson, cyan, violet, amber, white
    var id: String { rawValue }

    var base: Color {
        switch self {
        case .silver:  Color(hex: 0x777980)
        case .crimson: Color(hex: 0xB23A4E)
        case .cyan:    Color(hex: 0x3E8E9C)
        case .violet:  Color(hex: 0x7A62B8)
        case .amber:   Color(hex: 0xA87E35)
        case .white:   Color(hex: 0xC9CACE)
        }
    }

    /// Brighter variant for "on"/selected states, text and glows.
    var strong: Color {
        switch self {
        case .silver:  Color(hex: 0xB5B6BB)
        case .crimson: Color(hex: 0xD45468)
        case .cyan:    Color(hex: 0x5FB8C7)
        case .violet:  Color(hex: 0x9C86DA)
        case .amber:   Color(hex: 0xD2A452)
        case .white:   Color(hex: 0xE6E6E8)
        }
    }

    var displayName: String { rawValue.capitalized }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - Accent in the environment

private struct AccentKey: EnvironmentKey {
    static let defaultValue: VeilAccent = .silver
}

extension EnvironmentValues {
    var veilAccent: VeilAccent {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

// MARK: - Shapes

/// The desktop tab shape: top-right and bottom-left corners cut off.
struct ChamferedRectangle: InsettableShape {
    var cut: CGFloat = Veil.chamfer
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let c = min(cut, r.width / 2, r.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c))
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> ChamferedRectangle {
        var s = self
        s.inset += amount
        return s
    }
}

// MARK: - Glow

extension View {
    /// Soft accent halo. The desktop theme has no glow at all, so keep
    /// this for a few focal points (logo, focused field, selection).
    func veilGlow(_ color: Color, intensity: Double = 1) -> some View {
        self
            .shadow(color: color.opacity(0.45 * intensity), radius: 3)
            .shadow(color: color.opacity(0.25 * intensity), radius: 12)
    }
}
