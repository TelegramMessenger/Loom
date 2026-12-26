import Foundation
import LoomCore

extension LoomSearchEditor {
    package func fadeClear(from: Float, to: Float) {
        clear.add(CASpringAnimation.slide("opacity", from: from, to: to, playedIn: 0.3), forKey: "opacity")
    }
}

extension CGContext {
    package func recolor(_ image: CGImage, _ color: CGColor) {
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        draw(image, in: rect)
        setBlendMode(.sourceIn)
        setFillColor(color)
        fill(rect)
    }

    package func drawSearchGlyph(_ shape: LoomSearchFieldIcon, color: CGColor, factor: CGFloat) {
        scaleBy(x: factor, y: factor)
        setStrokeColor(color)
        setFillColor(color)
        setLineCap(.round)
        setLineWidth(LoomSearchFieldIcon.lineWidth)
        if shape.isSolid {
            fillEllipse(in: shape.circle)
            setBlendMode(.clear)
        } else {
            strokeEllipse(in: shape.circle)
        }
        for line in shape.lines {
            move(to: line.start)
            addLine(to: line.end)
        }
        strokePath()
    }
}
