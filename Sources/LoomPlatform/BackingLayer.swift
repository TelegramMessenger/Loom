#if canImport(QuartzCore)
import QuartzCore

extension LoomPlatformView {
    package var backingLayer: CALayer? { layer }
}
#endif
