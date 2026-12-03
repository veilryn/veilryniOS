import CoreText
import SwiftUI

/// Chakra Petch (SIL OFL 1.1, see Fonts/OFL.txt), bundled with the app.
/// Never use Aquire: its licence is non-commercial only.
enum VeilFont {
    enum Weight: String {
        case light = "ChakraPetch-Light"
        case regular = "ChakraPetch-Regular"
        case medium = "ChakraPetch-Medium"
        case semibold = "ChakraPetch-SemiBold"
        case bold = "ChakraPetch-Bold"

        /// One step heavier, for the Bold Text accessibility setting.
        var bolder: Weight {
            switch self {
            case .light: .regular
            case .regular: .medium
            case .medium: .semibold
            case .semibold, .bold: .bold
            }
        }
    }

    /// Registers the bundled fonts for this process only. Local files, no network.
    static func register() {
        let names: [Weight] = [.light, .regular, .medium, .semibold, .bold]
        for weight in names {
            guard let url = Bundle.module.url(
                forResource: weight.rawValue, withExtension: "ttf", subdirectory: "Fonts"
            ) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

/// Chakra Petch text that scales with Dynamic Type and honours Bold Text.
struct VeilTextStyle: ViewModifier {
    var size: CGFloat
    var weight: VeilFont.Weight
    var relativeTo: Font.TextStyle
    @Environment(\.legibilityWeight) private var legibility

    func body(content: Content) -> some View {
        let w = legibility == .bold ? weight.bolder : weight
        content.font(.custom(w.rawValue, size: size, relativeTo: relativeTo))
    }
}

extension View {
    func veilFont(
        _ size: CGFloat, _ weight: VeilFont.Weight = .regular,
        relativeTo style: Font.TextStyle = .body
    ) -> some View {
        modifier(VeilTextStyle(size: size, weight: weight, relativeTo: style))
    }
}
