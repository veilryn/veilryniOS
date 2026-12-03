// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import Common

/// Veilryn: the address field is drawn as desktop Veilryn's chamfered shape (top-right and
/// bottom-left corners cut) with a hairline border and a faint silver glow, instead of a rounded pill.
final class LocationContainer: UIView, ThemeApplicable {
    private enum UX {
        static let chamfer: CGFloat = 10
        static let borderWidth: CGFloat = 1
        static let glowRadius: CGFloat = 10
        static let glowOpacity: Float = 0.35
    }

    private let shapeLayer = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        layer.insertSublayer(shapeLayer, at: 0)
        shapeLayer.lineWidth = UX.borderWidth
        layer.shadowRadius = UX.glowRadius
        layer.shadowOffset = .zero
        layer.shadowOpacity = UX.glowOpacity
        layer.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The fill colour goes to the chamfered shape; the view itself stays clear.
    override var backgroundColor: UIColor? {
        get { shapeLayer.fillColor.map { UIColor(cgColor: $0) } }
        set {
            super.backgroundColor = .clear
            shapeLayer.fillColor = newValue?.cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let path = Self.chamferedPath(in: bounds.insetBy(dx: UX.borderWidth / 2, dy: UX.borderWidth / 2),
                                      cut: UX.chamfer)
        shapeLayer.frame = bounds
        shapeLayer.path = path
        layer.shadowPath = path
    }

    static func chamferedPath(in rect: CGRect, cut: CGFloat) -> CGPath {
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

    func updateShadowOpacityBasedOn(isAddressBarMinimized: Bool) {
        let targetOpacity = isAddressBarMinimized ? 0 : UX.glowOpacity
        shapeLayer.isHidden = isAddressBarMinimized
        guard layer.shadowOpacity != targetOpacity else { return }
        layer.shadowOpacity = targetOpacity
    }

    // MARK: - ThemeApplicable
    func applyTheme(theme: Theme) {
        let isLight = theme.type == .light
        shapeLayer.strokeColor = (isLight ? theme.colors.borderPrimary : VeilrynColors.graphite).cgColor
        layer.shadowColor = (isLight ? theme.colors.shadowStrong : VeilrynColors.accent).cgColor
    }
}
