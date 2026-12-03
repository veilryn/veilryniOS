// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit

/// The Veilryn start-page backdrop: a soft silver bloom near the top, a faint technical grid that fades
/// out down the page, and a slow scan line (left out with Reduce Motion). Purely decorative.
public final class VeilrynBackdropView: UIView {
    private enum UX {
        static let gridStep: CGFloat = 32
        static let gridLineWidth: CGFloat = 0.5
        static let scanPeriod: CFTimeInterval = 9
        static let scanTrail: CGFloat = 48
        static let scanReach: CGFloat = 0.7
    }

    private let bloom = CAGradientLayer()
    private let grid = CAShapeLayer()
    private let gridFade = CAGradientLayer()
    private let scan = CALayer()
    private let scanLine = CALayer()
    private let scanTrail = CAGradientLayer()
    private var animatedHeight: CGFloat = 0

    override public init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false

        bloom.type = .radial
        bloom.colors = [VeilrynColors.accent.withAlphaComponent(0.22).cgColor, UIColor.clear.cgColor]
        bloom.startPoint = CGPoint(x: 0.5, y: 0.12)
        layer.addSublayer(bloom)

        grid.fillColor = nil
        grid.strokeColor = VeilrynColors.border.withAlphaComponent(0.45).cgColor
        grid.lineWidth = UX.gridLineWidth
        gridFade.colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0.25).cgColor, UIColor.clear.cgColor]
        gridFade.locations = [0, 0.35, 0.7]
        grid.mask = gridFade
        layer.addSublayer(grid)

        scanTrail.colors = [UIColor.clear.cgColor, VeilrynColors.accentStrong.withAlphaComponent(0.06).cgColor]
        scanLine.backgroundColor = VeilrynColors.accentStrong.withAlphaComponent(0.22).cgColor
        scan.addSublayer(scanTrail)
        scan.addSublayer(scanLine)
        layer.addSublayer(scan)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(updateMotion),
                                               name: UIAccessibility.reduceMotionStatusDidChangeNotification,
                                               object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bloom.frame = bounds
        let radius = size.width * 0.75
        bloom.endPoint = CGPoint(x: 0.5 + radius / max(size.width, 1), y: 0.12 + radius / max(size.height, 1))

        grid.frame = bounds
        gridFade.frame = bounds
        let path = CGMutablePath()
        var x = size.width.truncatingRemainder(dividingBy: UX.gridStep) / 2
        while x < size.width {
            path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
            x += UX.gridStep
        }
        var y: CGFloat = 0
        while y < size.height {
            path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
            y += UX.gridStep
        }
        grid.path = path

        scan.frame = CGRect(x: 0, y: -UX.scanTrail, width: size.width, height: UX.scanTrail + 1)
        scanTrail.frame = CGRect(x: 0, y: 0, width: size.width, height: UX.scanTrail)
        scanLine.frame = CGRect(x: 0, y: UX.scanTrail, width: size.width, height: 1)
        CATransaction.commit()
        if size.height != animatedHeight { updateMotion() }
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        updateMotion()
    }

    @objc
    private func updateMotion() {
        scan.removeAllAnimations()
        guard window != nil, !UIAccessibility.isReduceMotionEnabled, bounds.height > 0 else {
            scan.isHidden = true
            return
        }
        scan.isHidden = false
        animatedHeight = bounds.height

        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = 0
        move.toValue = bounds.height * UX.scanReach
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 0]
        fade.keyTimes = [0, 0.5, 1]
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = UX.scanPeriod
        group.repeatCount = .infinity
        scan.add(group, forKey: "scan")
    }
}
