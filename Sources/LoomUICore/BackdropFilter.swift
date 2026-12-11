import Foundation

package struct LoomBackdropFilter: Equatable, Sendable {
    package var radius: CGFloat
    package var saturation: CGFloat
    package var brightness: CGFloat

    package init(radius: CGFloat, saturation: CGFloat = 1, brightness: CGFloat = 0) {
        self.radius = radius
        self.saturation = saturation
        self.brightness = brightness
    }
}
