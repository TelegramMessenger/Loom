import Foundation
import LoomUICore
import UWP
import WindowsFoundation

final class LoomCompositionClock {
    let properties: CompositionPropertySet
    private(set) var origin: Double = 0
    private let compositor: Compositor
    private static let span = 1_000_000.0

    init(compositor: Compositor) {
        self.compositor = compositor
        properties = try! compositor.createPropertySet()!
        try! properties.insertScalar("t", 0)
        start()
    }

    private func start() {
        let linear = try! compositor.createLinearEasingFunction()!
        let animation = try! compositor.createScalarKeyFrameAnimation()!
        try! animation.insertKeyFrame(0, 0, linear)
        try! animation.insertKeyFrame(1, Float(Self.span), linear)
        animation.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
        origin = LoomCACurrentMediaTime()
        try! properties.startAnimation("t", animation)
    }

    func hold(atMedia media: Double) {
        try! properties.stopAnimation("t")
        try! properties.insertScalar("t", Float(media - origin))
    }
}
