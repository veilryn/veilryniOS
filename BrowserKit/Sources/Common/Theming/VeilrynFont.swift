// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CoreText
import UIKit

/// Veilryn's UI typeface: Chakra Petch (SIL OFL 1.1, `Fonts/OFL.txt`), bundled with the app.
/// Registered for this process only, from local files: nothing is downloaded.
public enum VeilrynFont {
    private static let registered: Bool = {
        for name in ["Light", "Regular", "Medium", "SemiBold", "Bold"] {
            guard let url = Bundle.module.url(forResource: "ChakraPetch-\(name)",
                                              withExtension: "ttf",
                                              subdirectory: "Fonts") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

    /// Chakra Petch at `size` and the nearest bundled weight, or the system font if it can't be loaded.
    public static func font(ofSize size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        _ = registered
        return UIFont(name: name(for: weight), size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    private static func name(for weight: UIFont.Weight) -> String {
        switch weight {
        case ..<UIFont.Weight.regular: return "ChakraPetch-Light"
        case ..<UIFont.Weight.medium: return "ChakraPetch-Regular"
        case ..<UIFont.Weight.semibold: return "ChakraPetch-Medium"
        case ..<UIFont.Weight.bold: return "ChakraPetch-SemiBold"
        default: return "ChakraPetch-Bold"
        }
    }

    /// The weight a font descriptor asks for, `.regular` if it doesn't say.
    static func weight(of descriptor: UIFontDescriptor) -> UIFont.Weight {
        if descriptor.symbolicTraits.contains(.traitBold) { return .semibold }
        let traits = descriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        if let value = traits?[.weight] as? CGFloat { return UIFont.Weight(value) }
        return .regular
    }
}
