// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import SwiftUI

/// A rectangle with any of its corners cut, as the desktop panel draws its controls with CSS clip-paths.
struct CutCornerShape: InsettableShape {
    var topLeft: CGFloat = 0
    var topRight: CGFloat = 0
    var bottomRight: CGFloat = 0
    var bottomLeft: CGFloat = 0
    var inset: CGFloat = 0

    /// Buttons: top-left and bottom-right cut.
    static let button = CutCornerShape(topLeft: 7, bottomRight: 7)
    /// Site switches: one cut corner, top right.
    static let chip = CutCornerShape(topRight: 12)

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let limit = min(r.width, r.height) / 2
        let tl = min(topLeft, limit), tr = min(topRight, limit)
        let br = min(bottomRight, limit), bl = min(bottomLeft, limit)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + tl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + tr))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
        p.addLine(to: CGPoint(x: r.maxX - br, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - bl))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> CutCornerShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

enum VeilPanel {
    static let bg = Color(uiColor: VeilrynColors.bgToolbar)
    static let panel = Color(uiColor: VeilrynColors.bgPanel)
    static let elevated = Color(uiColor: VeilrynColors.bgElevated)
    static let border = Color(uiColor: VeilrynColors.border)
    static let graphite = Color(uiColor: VeilrynColors.graphite)
    static let text = Color(uiColor: VeilrynColors.textPrimary)
    static let muted = Color(uiColor: VeilrynColors.textSecondary)

    static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> Font {
        let scaled = UIFontMetrics.default.scaledValue(for: size)
        return Font(VeilrynFont.font(ofSize: scaled, weight: weight) as CTFont)
    }
}

struct VeilPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
