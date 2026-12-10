import Foundation
import LoomGeometry

public final class LoomGradient {
    public let colors: [LoomCoreColor]
    public let locations: [CGFloat]

    public init?(colorsSpace space: LoomColorSpace?, colors: [LoomCoreColor], locations: [CGFloat]?) {
        guard !colors.isEmpty else { return nil }
        let target = space ?? LoomColorSpace(name: LoomColorSpace.sRGB)!
        var converted: [LoomCoreColor] = []
        converted.reserveCapacity(colors.count)
        for color in colors {
            guard let value = color.converted(to: target, intent: .defaultIntent, options: nil) else { return nil }
            converted.append(value)
        }
        self.colors = converted
        self.locations = Self.spread(locations, colors.count)
    }

    public init?(colorSpace space: LoomColorSpace, colorComponents components: [CGFloat], locations: [CGFloat]?, count: Int) {
        let width = space.numberOfComponents + 1
        guard count > 0, components.count >= count * width else { return nil }
        var made: [LoomCoreColor] = []
        made.reserveCapacity(count)
        for index in 0..<count {
            guard let color = LoomCoreColor(colorSpace: space, components: Array(components[index * width ..< (index + 1) * width])) else { return nil }
            made.append(color)
        }
        colors = made
        self.locations = Self.spread(locations, count)
    }

    private static func spread(_ locations: [CGFloat]?, _ count: Int) -> [CGFloat] {
        if let locations, locations.count >= count { return Array(locations.prefix(count)) }
        if count == 1 { return [0] }
        return (0..<count).map { CGFloat($0) / CGFloat(count - 1) }
    }
}
