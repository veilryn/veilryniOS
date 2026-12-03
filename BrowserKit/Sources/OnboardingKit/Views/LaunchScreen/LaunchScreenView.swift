// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI
import Common

public struct LaunchScreenBackgroundView: View {
    private let windowUUID: WindowUUID
    private let themeManager: ThemeManager
    private let variant: OnboardingVariant

    public init(
        windowUUID: WindowUUID,
        themeManager: ThemeManager,
        variant: OnboardingVariant = .base
    ) {
        self.windowUUID = windowUUID
        self.themeManager = themeManager
        self.variant = variant
    }

    public var body: some View {
        OnboardingBackgroundView(
            windowUUID: windowUUID,
            themeManager: themeManager,
            variant: variant
        )
    }
}

public class LaunchScreenLoaderView: UIView {
    private let imageView: UIImageView = .build {
        $0.image = UIImage(named: OnboardingImageIdentifiers.firefoxLoader, in: Bundle.module, with: nil)
        $0.contentMode = .scaleAspectFit
    }

    override public init(frame: CGRect) {
        super.init(frame: frame)
        setupLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLayout() {
        addSubview(imageView)
        imageView.pinToSuperview()
    }

    public func startAnimating() {
        imageView.layer.removeAnimation(forKey: UX.LaunchScreen.Logo.animationKey)

        // Veilryn: a slow fade instead of spinning the (round, Firefox) logo.
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1.0
        pulse.toValue = 0.45
        pulse.duration = UX.LaunchScreen.Logo.rotationDuration / 2
        pulse.autoreverses = true
        pulse.repeatCount = HUGE
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        imageView.layer.add(pulse, forKey: UX.LaunchScreen.Logo.animationKey)
    }
}
