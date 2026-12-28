import SwiftUI

/// Custom silhouette for LoongIsland.
/// - When docked to a MacBook hardware notch (`hasNotch == true`), renders crisp
///   symmetrical concave top "ears" using true circular arcs curving seamlessly out
///   of the display's top bezel edge into continuous rounded bottom corners.
/// - When floating on a non-notched display (`hasNotch == false`), renders a sleek
///   continuous rounded pill silhouette.
struct IslandShape: Shape {
    var hasNotch: Bool
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    init(
        hasNotch: Bool,
        topCornerRadius: CGFloat = 10,
        bottomCornerRadius: CGFloat = 18
    ) {
        self.hasNotch = hasNotch
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    func path(in rect: CGRect) -> Path {
        guard hasNotch else {
            let maxRadius = min(rect.width, rect.height) * 0.5
            let radius = min(bottomCornerRadius, maxRadius)
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        }

        let topR = max(0, min(topCornerRadius, rect.width * 0.12, rect.height * 0.42))
        let maxBottom = min((rect.width - 2 * topR) * 0.45, max(0, rect.height - topR))
        let bottomR = max(0, min(bottomCornerRadius, maxBottom))

        var path = Path()

        // Top bezel edge left-most flare point
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Concave left ear (true 90° circular arc curving down into the left wall)
        if topR > 0.1 {
            path.addArc(
                center: CGPoint(x: rect.minX, y: rect.minY + topR),
                radius: topR,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
        } else {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        }

        // Left vertical edge down to bottom-left corner
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - bottomR))

        // Bottom-left rounded corner
        if bottomR > 0.1 {
            path.addArc(
                center: CGPoint(x: rect.minX + topR + bottomR, y: rect.maxY - bottomR),
                radius: bottomR,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
        } else {
            path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY))
        }

        // Bottom horizontal edge
        path.addLine(to: CGPoint(x: rect.maxX - topR - bottomR, y: rect.maxY))

        // Bottom-right rounded corner
        if bottomR > 0.1 {
            path.addArc(
                center: CGPoint(x: rect.maxX - topR - bottomR, y: rect.maxY - bottomR),
                radius: bottomR,
                startAngle: .degrees(90),
                endAngle: .degrees(0),
                clockwise: true
            )
        } else {
            path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.maxY))
        }

        // Right vertical edge up to concave ear
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))

        // Concave right ear (true 90° circular arc flaring back to top bezel)
        if topR > 0.1 {
            path.addArc(
                center: CGPoint(x: rect.maxX, y: rect.minY + topR),
                radius: topR,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }

        path.closeSubpath()
        return path
    }
}
