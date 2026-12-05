import LoomCore
import LoomPlatform

public struct LoomGlideEdgeArrival: Equatable {
    public let time: CFTimeInterval
    public let velocity: CGFloat
}

public struct LoomTouchReleaseReport: Equatable {
    public let recognizerVelocity: CGFloat
    public let usedVelocity: CGFloat
    public let decelerates: Bool
    public let vScale: CGFloat
    public let streak: Int
}

extension LoomView {
    public var onGlidePlanChanged: ((Element, LoomGlidePlanPath?) -> Void)? {
        get { layerScroll?.onGlidePlanChanged }
        set { if newValue != nil || layerScroll != nil { layerScrollMotion.onGlidePlanChanged = newValue } }
    }

    public var onUserScrollStep: ((Element, CGFloat, CFTimeInterval) -> Void)? {
        get { layerScroll?.onUserScrollStep }
        set { if newValue != nil || layerScroll != nil { layerScrollMotion.onUserScrollStep = newValue } }
    }

    #if os(iOS)
    public var onTouchRelease: ((Element, LoomTouchReleaseReport) -> Void)? {
        get { layerScroll?.onTouchRelease }
        set { if newValue != nil || layerScroll != nil { layerScrollMotion.onTouchRelease = newValue } }
    }
    #endif
}
