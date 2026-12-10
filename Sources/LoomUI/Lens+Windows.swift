#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

final class LoomLensRuntime {
    static let shared: LoomLensRuntime? = nil
    static let portalType: LoomCALayer.Type? = nil

    private init() {}
}

final class LoomLensLayers {
    let root = LoomLensLayers.plain()
    let content = LoomLensLayers.plain()
    let hasSurface = false
    private(set) var currentFrame: CGRect?
    private(set) var currentProgress: CGFloat?

    static func plain() -> LoomCALayer {
        let l = LoomCALayer()
        l.anchorPoint = .zero
        l.masksToBounds = false
        l.delegate = LoomActionlessDelegate.shared
        return l
    }

    init(runtime: LoomLensRuntime) {
        root.addSublayer(content)
    }

    func layoutHost(_ bounds: CGRect) {
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        root.frame = bounds
        content.frame = bounds
        LoomCATransaction.commit()
    }

    func update(lensFrame: CGRect, progress: CGFloat, backingScale: CGFloat, animation: LoomLensAnimation, restingBlurRadius: CGFloat, restingTint: LoomCGColor?, sources: [LoomLensSource]) {
        currentFrame = lensFrame
        currentProgress = progress
    }

    func reset() {
        currentFrame = nil
        currentProgress = nil
    }
}
#endif
