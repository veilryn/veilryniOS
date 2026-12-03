// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit

public struct NovaDarkTheme: Theme {
    public var type: ThemeType = .dark
    private let palette = NovaDarkColourPalette()
    public var colors: ThemeColourPalette { palette }
    public var isNova = true

    public init() {}
}

/// `NovaNightModeTheme` is the same as `NovaDarkTheme` but with a different `type`. This
/// is because we want to be able to change theme types even when night mode
/// is on, so, we have to differentiate between night mode's dark theme
/// and a regular dark theme.
public struct NovaNightModeTheme: Theme {
    public var type: ThemeType = .nightMode
    private let palette = NovaDarkColourPalette()
    public var colors: ThemeColourPalette { palette }
    public var isNova = true

    public init() {}
}

// Veilryn: tokens mapped to desktop Veilryn's monochrome palette (VeilrynColors).
private struct NovaDarkColourPalette: ThemeColourPalette {
    private let fallbackPalette: ThemeColourPalette = DarkTheme().colors

    // MARK: - Layer

    var layer1: UIColor = VeilrynColors.bgPrimary
    var layer2: UIColor = VeilrynColors.bgPanel
    var layer3: UIColor = VeilrynColors.bgPanel
    var layer4: UIColor = VeilrynColors.bgElevated
    var layerSurfaceLow = VeilrynColors.bgPrimary
    var layerSurfaceMedium = VeilrynColors.bgElevated
    var layerSurfaceMediumAlt: UIColor = VeilrynColors.border
    var layerSurfaceMediumAltGlass = VeilrynColors.bgToolbar
    var layerSurfaceMediumAlpha = VeilrynColors.bgElevated.withAlphaComponent(0.4)
    var layerAccentSubtle: UIColor = VeilrynColors.accent.withAlphaComponent(0.22)
    var layerInverse: UIColor = VeilrynColors.accentStrong
    var layerWarning: UIColor = NovaColors.Yellow70
    var layerSuccess: UIColor = NovaColors.Green70
    var layerCritical: UIColor = NovaColors.Red70
    var layerInformation: UIColor = NovaColors.Blue70
    var layerSepia: UIColor = NovaColors.Yellow0
    var layerAutofillText: UIColor = VeilrynColors.accent.withAlphaComponent(0.55)
    var layerSelectedText: UIColor = VeilrynColors.accent.withAlphaComponent(0.55)
    var layerGlassTintNova: UIColor = VeilrynColors.bgMain.withAlphaComponent(0.58)
    let layerTabGroupGlassTint: UIColor = NovaColors.White.withAlphaComponent(0.85)
    var layerGlassSelectedFill: UIColor = VeilrynColors.graphite
    var layerAccentPrivateNonOpaque: UIColor { layerAccentSubtle }
    var layerToolbarGlass: UIColor = VeilrynColors.bgToolbar

    // MARK: - Action

    var actionPrimary: UIColor = VeilrynColors.accentStrong
    var actionPrimaryHover: UIColor = VeilrynColors.textPrimary
    var actionPrimaryDisabled: UIColor = VeilrynColors.accentStrong.withAlphaComponent(0.4)
    var actionSecondary: UIColor = VeilrynColors.graphite
    var actionSecondaryHover: UIColor = VeilrynColors.graphiteHover
    var actionSecondaryDisabled: UIColor = VeilrynColors.graphite.withAlphaComponent(0.5)
    var actionWarning: UIColor = NovaColors.Yellow30
    var actionSuccess: UIColor = NovaColors.Green30
    var actionCritical: UIColor = NovaColors.Red30
    var actionInformation: UIColor = NovaColors.Blue30
    var formKnob: UIColor = NovaColors.White
    var formSurfaceOff: UIColor = VeilrynColors.graphite
    var actionTabActive: UIColor = VeilrynColors.bgElevated
    var actionTabInactive: UIColor = VeilrynColors.bgPrimary
    var actionCloseButton: UIColor = VeilrynColors.bgElevated

    // MARK: - Text

    var textPrimary: UIColor = VeilrynColors.textPrimary
    var textSecondary: UIColor = VeilrynColors.textSecondary
    var textDisabled: UIColor = VeilrynColors.textPrimary.withAlphaComponent(0.4)
    var textAccent: UIColor = VeilrynColors.accentStrong
    var textCritical: UIColor = NovaColors.Red30
    var textInverted: UIColor = VeilrynColors.bgPrimary
    var textInvertedDisabled: UIColor = VeilrynColors.bgPrimary.withAlphaComponent(0.4)
    var textOnDark: UIColor = VeilrynColors.textPrimary
    var textOnLight: UIColor = VeilrynColors.bgPrimary
    var textColorPrimary: UIColor = VeilrynColors.textPrimary
    var textToast: UIColor = VeilrynColors.bgPrimary

    // MARK: - Icon

    var iconPrimary: UIColor = VeilrynColors.textPrimary
    var iconSecondary: UIColor = VeilrynColors.textSecondary
    var iconDisabled: UIColor = VeilrynColors.textPrimary.withAlphaComponent(0.4)
    var iconAccent: UIColor = VeilrynColors.accentStrong
    var iconCritical: UIColor = NovaColors.Red30
    var iconInverted: UIColor = VeilrynColors.bgPrimary
    var iconOnColor: UIColor = VeilrynColors.textPrimary
    var iconOnColorDisabled: UIColor = VeilrynColors.textPrimary.withAlphaComponent(0.4)
    var iconSpinner: UIColor = NovaColors.Gray40
    var iconPrivate: UIColor = NovaColors.Violet50

    // MARK: - Border

    var borderPrimary: UIColor = VeilrynColors.border
    var borderStrong: UIColor = VeilrynColors.graphite
    var borderInverted: UIColor = NovaColors.Gray15
    var borderAccentToast: UIColor = VeilrynColors.accent
    var borderRadioButtonDefault: UIColor = NovaColors.Gray45

    // MARK: - Shadow

    var shadowSubtle: UIColor = NovaColors.Gray80.withAlphaComponent(0.10)
    var shadowDefault: UIColor = NovaColors.Gray80.withAlphaComponent(0.12)
    var shadowStrong: UIColor = NovaColors.Gray80.withAlphaComponent(0.16)
    var shadowBorder: UIColor = NovaColors.Gray65.withAlphaComponent(0.50)

    // MARK: - Tab Group

    let tabGroupYellow = NovaColors.Yellow30
    let tabGroupOrange = NovaColors.Orange30
    let tabGroupRed = NovaColors.Red30
    let tabGroupPink = NovaColors.Pink30
    let tabGroupPurple = NovaColors.Violet30
    let tabGroupBlue = NovaColors.Blue30
    let tabGroupCyan = NovaColors.Cyan30
    let tabGroupGreen = NovaColors.Green30
    let tabGroupGrey = NovaColors.Gray40
    let tabGroupNoColor = NovaColors.Gray75

    // MARK: - Gradients

    var gradient = Gradient(colors: [VeilrynColors.graphite, VeilrynColors.border])
    var gradientAccent = Gradient(colors: [VeilrynColors.accentStrong, VeilrynColors.accent])
    var gradientAccentSubtle = Gradient(colors: [
        NovaColors.VioletDesaturated90.withAlphaComponent(0.5),
        NovaColors.Orange70.withAlphaComponent(0.5)
    ])
    var gradientAIStrong = Gradient(colors: [
        NovaColors.Violet50,
        NovaColors.Pink40,
        NovaColors.Orange30
    ])
    var gradientBorder = Gradient(colors: [VeilrynColors.accentStrong, VeilrynColors.accent])
    var gradientTabBorderYellow: Gradient { NovaTabGroupGradients.yellow }
    var gradientTabBorderOrange: Gradient { NovaTabGroupGradients.orange }
    var gradientTabBorderRed: Gradient { NovaTabGroupGradients.red }
    var gradientTabBorderPink: Gradient { NovaTabGroupGradients.pink }
    var gradientTabBorderPurple: Gradient { NovaTabGroupGradients.purple }
    var gradientTabBorderBlue: Gradient { NovaTabGroupGradients.blue }
    var gradientTabBorderCyan: Gradient { NovaTabGroupGradients.cyan }
    var gradientTabBorderGreen: Gradient { NovaTabGroupGradients.green }
    var gradientTabBorderGrey: Gradient { NovaTabGroupGradients.darkGrey }
    var gradientTabBorderNoColor: Gradient { NovaTabGroupGradients.darkNoColor }
    var gradientPrivacy = Gradient(colors: [
        NovaColors.Purple40,
        NovaColors.Purple20
    ])
    var gradientPrivacyMask = Gradient(colors: [NovaColors.White, NovaColors.Violet20])
    var gradientWidgetSurface = Gradient(colors: [NovaColors.Gray70, NovaColors.Gray90])
    var gradientWidgetSurfaceStandard = Gradient(colors: [NovaColors.Gray60, NovaColors.Gray65])
    var gradientWidgetSurfacePrivate = Gradient(colors: [NovaColors.VioletDesaturated70, NovaColors.VioletDesaturated60])
    var gradientAIStrongStop1: UIColor = NovaColors.Violet50
    var gradientAIStrongStop2: UIColor = NovaColors.Pink40
    var gradientAIStrongStop3: UIColor = NovaColors.Orange30

    // Default values from DarkTheme
    var layerGradient: Gradient { fallbackPalette.layerGradient }
    var layerGradientURL: Gradient { fallbackPalette.layerGradientURL }
    var layerGradientSummary: Gradient { fallbackPalette.layerGradientSummary }
    var layerScrim: UIColor { VeilrynColors.bgMain.withAlphaComponent(0.9) }
    var layerCriticalSubdued: UIColor { fallbackPalette.layerCriticalSubdued }
    var layerEmphasis: UIColor { VeilrynColors.bgElevated }
    var layer5Hover: UIColor { fallbackPalette.layer5Hover }
    var indicatorActive: UIColor { VeilrynColors.textPrimary }
    var indicatorInactive: UIColor { VeilrynColors.graphite }
    var iconAccentViolet: UIColor { fallbackPalette.iconAccentViolet }
    var iconAccentBlue: UIColor { fallbackPalette.iconAccentBlue }
    var iconAccentPink: UIColor { fallbackPalette.iconAccentPink }
    var iconAccentGreen: UIColor { fallbackPalette.iconAccentGreen }
    var iconAccentYellow: UIColor { fallbackPalette.iconAccentYellow }

    // MARK: - Deprecated
    var layer5: UIColor { layerSurfaceMedium }
    var layerGradientOverlay: Gradient { fallbackPalette.layerGradientOverlay }
    var layerHomepage: Gradient { Gradient(colors: [VeilrynColors.bgPrimary, VeilrynColors.bgPrimary, VeilrynColors.bgPrimary]) }
    var layerAccentNonOpaque: UIColor { VeilrynColors.accent.withAlphaComponent(0.22) }
    var layerAccentPrivate: UIColor { fallbackPalette.layerAccentPrivate }
    var gradientOnboardingStop1: UIColor { VeilrynColors.graphite }
    var gradientOnboardingStop2: UIColor { VeilrynColors.accent }
    var gradientOnboardingStop3: UIColor { VeilrynColors.border }
    var gradientOnboardingStop4: UIColor { VeilrynColors.accentStrong }
    var iconRatingNeutral: UIColor { fallbackPalette.iconRatingNeutral }
    var borderSecondary: UIColor { VeilrynColors.graphite }
    var borderAccent: UIColor { VeilrynColors.accent }
    var borderAccentNonOpaque: UIColor { VeilrynColors.accent.withAlphaComponent(0.22) }
    var borderAccentPrivate: UIColor { fallbackPalette.borderAccentPrivate }
    var borderToolbarDivider: UIColor { VeilrynColors.border }

    var faviconLetterColorSet: FaviconLetterColorSet = NovaFaviconColorSet()
}
