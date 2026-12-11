import Foundation

package struct LoomBackdropFilter: Equatable, Sendable {
    package var radius: CGFloat
    package var saturation: CGFloat
    package var brightness: CGFloat
    package var behindWindow: Bool

    package init(radius: CGFloat, saturation: CGFloat = 1, brightness: CGFloat = 0, behindWindow: Bool = false) {
        self.radius = radius
        self.saturation = saturation
        self.brightness = brightness
        self.behindWindow = behindWindow
    }
}
