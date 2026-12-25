#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public extension LoomNativeContentProvider {
    var layer: SimpleLayer { nativeContent as? SimpleLayer ?? SimpleLayer() }
}

public extension LoomLayerProvider {
    var layer: SimpleLayer { nativeContent as? SimpleLayer ?? SimpleLayer() }
}

extension LoomView {
    var isRightToLeftLayout: Bool { userInterfaceLayoutDirection == .rightToLeft }

    var effectsHost: SimpleLayer? {
        let host = LoomPresentationHost(frame: bounds)
        host.masksToBounds = false
        host.autoresizingMask = [.width, .height]
        host.layer?.zPosition = 10_000
        addSubview(host)
        return host.layer
    }

    func finishOverlay(after duration: Double, _ work: @escaping () -> Void) {
        LoomHostMotion.later(duration, work)
    }

}

public extension LoomView {
    @discardableResult
    func releaseNativeControl(for element: Element) -> LoomNativeControl? {
        let control = slots?.control(of: element)
        return releaseNative(for: element) == nil ? nil : control
    }

    @discardableResult
    func adoptNative(_ control: LoomNativeControl, forElementId id: String) -> Bool {
        guard let slots else { return false }
        let element = element(id: id)
        slots.adopt(control, forElementId: id, element)
        guard let element else { return false }
        regain(element)
        guard committed else { return false }
        updateNow()
        return slots.host(of: element) === control.mountHost
    }
}

extension LoomParabola {
    static func hold(_ layer: SimpleLayer, on flight: OverlayEffectPlan.Flight, for duration: Double, in container: SimpleLayer) {
        animate(layer, from: flight.from, to: flight.to, duration: duration, elevation: flight.elevation, peak: flight.scale, removeOnCompletion: false)
    }

    public static func animate(_ flying: SimpleLayer, from: CGPoint, to: CGPoint, duration: Double, elevation: CGFloat = 50,
                               peak: Double = 2, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        let flight = OverlayEffectPlan.Flight(from: from, to: to, elevation: elevation, scale: peak), rest = flying.position
        flying.play(for: duration, holds: !removeOnCompletion, { elapsed in
            let (center, scale) = flight.pose(at: duration > 0 ? elapsed / duration : 1)
            return LoomLayerKeyframes.Pose(offset: CGPoint(x: center.x - rest.x, y: center.y - rest.y), scale: CGSize(width: scale, height: scale))
        }, completion: completion)
    }
}
#endif
