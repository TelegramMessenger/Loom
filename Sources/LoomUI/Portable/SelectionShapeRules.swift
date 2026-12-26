import Foundation
import LoomCore
import LoomGeometry

public typealias LoomSelectionShape = LoomSelectionShapeModel

extension LoomSelectionShape {
    static func svgPoint(_ point: CGPoint, offset: CGPoint) -> String {
        func format(_ value: CGFloat) -> String {
            let rounded = (value * 100).rounded() / 100
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.2f", Double(rounded))
        }
        return format(point.x + offset.x) + " " + format(point.y + offset.y)
    }

    static func svgCommand(_ letter: String, _ points: [CGPoint], offset: CGPoint) -> String {
        letter + points.map { svgPoint($0, offset: offset) }.joined(separator: " ")
    }
}
