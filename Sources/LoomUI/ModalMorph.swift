import AppKit
import LoomCore
import LoomNavigation

public final class LoomModalMorph {
    public static let allCorners = LoomModalTransition.allCorners

    public static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public static var captureScreenRect: ((CGRect, UInt32) -> CGImage?)?
    public static var primaryScreenHeight: () -> CGFloat? = { NSScreen.screens.first?.frame.height }
    public static var durationScale: () -> Double = { 1 }
    public static var roundedCornerRadius: ((NSView) -> CGFloat?)?
    public static var beep: () -> Void = { NSSound.beep() }

    private static let settings = LoomModalTransition.Settings(
        reduceMotion: { LoomModalMorph.reduceMotion() },
        durationScale: { LoomModalMorph.durationScale() },
        snapshot: snapshotImage,
        configureMask: { $0.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()] },
        prepareViews: LoomModalView.prepare,
        makeDelegate: LoomAnimationCompletion.init
    )

    private let transition: LoomModalTransition

    private init(_ transition: LoomModalTransition) {
        self.transition = transition
    }

    public var isOpening: Bool { transition.isOpening }
    public var presentedOpeningFrame: NSRect? { transition.presentedOpeningFrame }

    @discardableResult
    public static func open(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalMorph.allCorners, from controlRect: NSRect, to modalRect: NSRect, completion: @escaping () -> Void) -> LoomModalMorph? {
        LoomModalTransition.open(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent,
                                 controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor,
                                 borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius,
                                 controlCornerRadius: controlCornerRadius, controlCorners: controlCorners,
                                 from: controlRect, to: modalRect, settings: settings, completion: completion).map(LoomModalMorph.init)
    }

    @discardableResult
    public static func close(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalMorph.allCorners, to controlRect: NSRect, from modalRect: NSRect, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, completion: @escaping () -> Void) -> LoomModalMorph? {
        LoomModalTransition.close(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent,
                                 controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor,
                                 borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius,
                                 controlCornerRadius: controlCornerRadius, controlCorners: controlCorners,
                                 to: controlRect, from: modalRect, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion).map(LoomModalMorph.init)
    }

    public func retarget(to modal: NSRect, contentSize: CGSize) {
        transition.retarget(to: modal, contentSize: contentSize)
    }

    static func displayedBounds(_ view: NSView) -> NSRect {
        LoomModalTransition.displayedBounds(view)
    }

    public static func controlImage(_ view: NSView) -> CGImage? {
        guard view.window != nil, view.bounds.width >= 1, view.bounds.height >= 1 else {
            return nil
        }
        if view.subviews.isEmpty, let contents = view.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            return (contents as! CGImage)
        }
        return controlImage(view, rect: displayedBounds(view))
    }

    public static func controlImage(_ view: NSView, rect: NSRect) -> CGImage? {
        guard let window = view.window, rect.width >= 1, rect.height >= 1 else {
            return nil
        }
        let ns = window.convertToScreen(view.convert(rect, to: nil))
        guard let id = UInt32(exactly: window.windowNumber) else { return nil }
        if let captureScreenRect { return captureScreenRect(ns, id) }
        let cg = LoomModalMorphGeometry.cgScreenRect(nsRect: ns, primaryScreenHeight: primaryScreenHeight())
        return capture(cg, window: id)
    }

    package static func capture(_ cg: CGRect, window: UInt32) -> CGImage? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
            return nil
        }
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let create = unsafeBitCast(symbol, to: Fn.self)
        guard let image = create(cg, 8, window, 1)?.takeRetainedValue(), image.width > 0 else {
            return nil
        }
        return image
    }

    public static func snapshotImage(_ view: NSView) -> CGImage? {
        guard view.bounds.width >= 1, view.bounds.height >= 1 else {
            return nil
        }
        view.layoutSubtreeIfNeeded()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            if let image = rep.cgImage, !isMostlyBlank(image) {
                return image
            }
        }
        return renderToImage(view)
    }

    private static func renderToImage(_ view: NSView) -> CGImage? {
        guard let layer = view.layer else {
            return nil
        }
        let scale = view.window?.loomRasterScale ?? 2
        guard let (width, height) = LoomModalMorphGeometry.snapshotPixelSize(boundsSize: view.bounds.size, scale: scale),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        forceLayerDisplay(view)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    private static func forceLayerDisplay(_ view: NSView) {
        view.layer?.setNeedsDisplay()
        view.layer?.displayIfNeeded()
        for subview in view.subviews {
            forceLayerDisplay(subview)
        }
    }

    private static func isMostlyBlank(_ image: CGImage) -> Bool {
        let side = LoomModalMorphGeometry.blankSampleSide
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return false
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let sample = ctx.makeImage(), let data = sample.dataProvider?.data else { return false }
        return LoomModalMorphGeometry.isMostlyBlank(pixels: data as Data, width: side, height: side, bytesPerRow: sample.bytesPerRow)
    }

    public static func controlShape(_ view: NSView, coverageRatio: CGFloat = 0.7) -> (radius: CGFloat, corners: CACornerMask) {
        LoomModalMorphGeometry.controlShape(
            root: view,
            allCorners: allCorners,
            coverageRatio: coverageRatio,
            boundsSize: { $0.bounds.size },
            overrideRadius: { roundedCornerRadius?($0) },
            providedShape: { ($0 as? LoomMorphCornerProviding).map { ($0.morphCornerRadius, $0.morphCorners) } },
            layerCornerRadius: { $0.layer?.cornerRadius ?? 0 },
            children: { $0.subviews }
        )
    }

    public func cancel() {
        transition.cancel()
    }
}

extension ModalMorphOrigin.Control where Image == CGImage, Corners == CACornerMask, Live == (layer: CALayer, host: NSView) {
    init(view: NSView, isHeld: Bool, in target: NSView, shape: @escaping (NSView) -> (radius: CGFloat, corners: CACornerMask)) {
        let source = view as? LoomMorphLiveLandingSource
        self.init(isHeld: isHeld, landsLive: source != nil, live: {
            guard let layer = source?.morphLandingLayer, let host = view.superview else { return nil }
            return (layer, host)
        }, shape: {
            let rect = target.convert(view.bounds, from: view)
            let outline = shape(view)
            return .init(rect: rect, radius: outline.radius, corners: outline.corners)
        })
    }

    init(region: LoomDocumentModal.Region, isHeld: Bool, in target: NSView) {
        self.init(isHeld: isHeld, landsLive: region.landingLayer != nil, live: {
            region.landingLayer?().map { ($0, region.view) }
        }, shape: {
            .init(rect: target.convert(region.rect, from: region.view), radius: region.cornerRadius, corners: LoomModalMorph.allCorners)
        })
    }
}
