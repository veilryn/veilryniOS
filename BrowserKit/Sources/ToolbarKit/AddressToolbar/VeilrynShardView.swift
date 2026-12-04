// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import Common

/// Veilryn's "Shard": the floating, chamfered island behind the address toolbar. A dark body with one
/// flat graphite outline, no glow and no motion. Purely decorative.
final class VeilrynShardView: UIView, ThemeApplicable {
    private enum UX {
        static let cut: CGFloat = 12
        static let borderWidth: CGFloat = 1.5
    }

    private let body = CAGradientLayer()
    private let bodyMask = CAShapeLayer()
    private let border = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false

        body.mask = bodyMask
        layer.addSublayer(body)

        border.fillColor = nil
        border.lineWidth = UX.borderWidth
        layer.addSublayer(border)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let inset = UX.borderWidth / 2
        let path = Self.path(in: bounds.insetBy(dx: inset, dy: inset), cut: UX.cut)
        body.frame = bounds
        bodyMask.path = path
        border.path = path
        CATransaction.commit()
    }

    /// The Shard outline: top-right and bottom-left corners cut, like desktop Veilryn's tabs.
    static func path(in rect: CGRect, cut: CGFloat) -> CGPath {
        let c = min(cut, rect.width / 2, rect.height / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - c, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + c))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + c, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - c))
        path.closeSubpath()
        return path
    }

    // MARK: - ThemeApplicable
    func applyTheme(theme: Theme) {
        let isLight = theme.type == .light
        body.colors = isLight
            ? [theme.colors.layer2.cgColor, theme.colors.layer2.cgColor]
            : [UIColor(rgb: 0x17171A).cgColor, UIColor(rgb: 0x0D0D0F).cgColor]
        border.strokeColor = (isLight ? theme.colors.borderPrimary : VeilrynColors.graphite).cgColor
    }
}
