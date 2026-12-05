#if canImport(QuartzCore)
import LoomCore
import QuartzCore

public struct LoomGlidePath {
    public let times: [TimeInterval]
    public let offsets: [CGFloat]
    public let content: CALayer
}

public struct LoomGlidePlanPath {
    public enum Kind: Equatable {
        case release, retarget, brake

        init(_ kind: LoomGlidePlanReport.Kind) {
            switch kind {
            case .release: self = .release
            case .retarget: self = .retarget
            case .brake: self = .brake
            }
        }
    }

    public let id: UInt64
    public let kind: Kind
    public let times: [TimeInterval]
    public let offsets: [CGFloat]
    public let content: CALayer
    public let edgeArrival: LoomGlideEdgeArrival?
}

extension LoomView {
    public var onGlidePlanChanged: ((Element, LoomGlidePlanPath?) -> Void)? {
        get { layerScroll?.glide.onApplePlanChanged }
        set { if newValue != nil || layerScroll != nil { layerScrollMotion.glide.onApplePlanChanged = newValue } }
    }

    public func glidePlan(of e: Element) -> LoomGlidePlanPath? {
        (e.renderObject as? ScrollLayer)?.glidePlanPublication?.path
    }

    public func glidePath(of e: Element) -> LoomGlidePath? {
        guard let layer = e.renderObject as? ScrollLayer else { return nil }
        if let track = layer.glideTrack, !track.times.isEmpty {
            let base = track.position - layer.glideLead
            return LoomGlidePath(times: track.times, offsets: track.times.map { track.offset(at: $0) + base }, content: layer.content)
        }
        guard let blend = layer.trackingBlend, layer.content.convertTime(CACurrentMediaTime(), from: nil) < blend.end else { return nil }
        return LoomGlidePath(times: [blend.begin, blend.end], offsets: [-layer.glideLead - blend.from, -layer.glideLead], content: layer.content)
    }
}

extension LoomFrameClock {
    static func now() -> TimeInterval { CACurrentMediaTime() }
}
#endif
