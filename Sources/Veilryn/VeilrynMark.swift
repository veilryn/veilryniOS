import SwiftUI

/// The Veilryn V, traced from the logo (same geometry as the desktop's
/// brand menu icon in veilryn-chrome.css, 16x16 viewBox).
struct VeilrynMark: View {
    var light: Color = Veil.markLight
    var dark: Color = Veil.markDark

    var body: some View {
        ZStack {
            MarkFacets(polygons: Self.darkFacets).fill(dark)
            MarkFacets(polygons: Self.lightFacets).fill(light)
        }
        .aspectRatio(15 / 9.94, contentMode: .fit)
        .accessibilityHidden(true)
    }

    // Outer arm faces and the diamond at the tip.
    static let lightFacets: [[CGPoint]] = [
        [p(0.5, 3), p(4.19, 3), p(4.7, 3.66), p(5.42, 9.31)],
        [p(15.5, 3), p(11.9, 3), p(11.39, 3.66), p(10.63, 9.31)],
        [p(8.02, 8.83), p(9.5, 10.88), p(8.02, 12.94), p(6.56, 10.88)],
    ]
    // Inner faces.
    static let darkFacets: [[CGPoint]] = [
        [p(4.19, 3), p(8.02, 7.66), p(8.02, 8.83), p(6.56, 10.88), p(5.42, 9.31), p(4.7, 3.66)],
        [p(11.9, 3), p(8.02, 7.66), p(8.02, 8.83), p(9.5, 10.88), p(10.63, 9.31), p(11.39, 3.66)],
    ]

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
}

/// Draws polygons from the logo's 16x16 space, cropped to the mark's
/// bounds (x 0.5...15.5, y 3...12.94) and scaled to fit the rect.
struct MarkFacets: Shape {
    var polygons: [[CGPoint]]
    private let bounds = CGRect(x: 0.5, y: 3, width: 15, height: 9.94)

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / bounds.width, rect.height / bounds.height)
        let ox = rect.midX - bounds.width * s / 2
        let oy = rect.midY - bounds.height * s / 2
        var path = Path()
        for poly in polygons {
            let pts = poly.map {
                CGPoint(x: ox + ($0.x - bounds.minX) * s, y: oy + ($0.y - bounds.minY) * s)
            }
            path.addLines(pts)
            path.closeSubpath()
        }
        return path
    }
}
