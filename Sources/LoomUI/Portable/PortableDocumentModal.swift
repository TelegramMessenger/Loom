#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public typealias LoomPlatformLayer = SimpleLayer

extension SimpleLayer: Equatable {
    public static func == (a: SimpleLayer, b: SimpleLayer) -> Bool { a === b }
}

public typealias LoomPlatformCorners = CACornerMask

public enum LoomModalMorph {
    public static let allCorners = LoomPlatformCorners.all
    public static var reduceMotion: () -> Bool = { LoomPortableInput.shared.reducesMotion }
    public static var beep: () -> Void = {}
}

extension LoomDocumentModal {
    static let platform = PlatformHost(morph: engineMorph, hold: { hideSource($0) }, arrowCursor: {}, prepare: { _, attach in attach(); return {} }, controlShape: controlShape)

    static func engineMorph(_ request: MorphRequest) -> LoomDocumentModalMorphing? {
        if let bubble = LoomModalBubble(request) { return bubble }
        request.completion()
        return nil
    }

    private static func controlShape(_ view: LoomHostView) -> (radius: CGFloat, corners: LoomPlatformCorners) {
        LoomModalMorphGeometry.controlShape(root: view, allCorners: .all, boundsSize: { $0.bounds.size }, overrideRadius: { _ in nil }, providedShape: {
            if let shape = $0 as? LoomMorphCornerProviding { return (shape.morphCornerRadius, shape.morphCorners) }
            return $0.cornerRadius > 0 ? ($0.cornerRadius, $0.maskedCorners) : nil
        }, layerCornerRadius: { ($0 as? LoomLayerView)?.hosted.cornerRadius ?? 0 }, children: { $0.subviews })
    }
}

extension LoomHostView: ModalHeldSource {
    var hostsVisualEffect: Bool { false }

    var heldOpacity: Float? {
        get { Float(alphaValue) }
        set { if let newValue { alphaValue = CGFloat(newValue) } }
    }

    func holdDidChange(_ isHeld: Bool) { (self as? LoomMorphHoldObserving)?.morphHoldDidChange(isHeld) }
}

extension LoomHost {
    func place(at origin: CGPoint) { frame.origin = origin }
}

extension LoomHostWindow {
    var isComposing: Bool { false }
}

public final class LoomDocumentModalView: LoomHostView {
    public let loomView: LoomView
    public let containerHost = LoomPresentationHost(frame: .zero)
    public let contentView = LoomHostView(frame: .zero)
    let core: DocumentModalViewCore
    public var isOverlay = false
    public var redirectsMouse = false
    public var isMorphing = false
    public var onEvent: ((String, [Value]) -> Void)?
    public var onParentResize: ((CGSize) -> Void)?
    public var footerView: LoomHostView?
    var isPassivePreview = false

    public var view: LoomHostView { self }
    var outline: CGFloat { get { cornerRadius } set { cornerRadius = newValue } }

    public init(frame: CGRect, chrome: LoomDocumentModal.Chrome) {
        contentView.autoresizesSubviews = false
        contentView.isEventLess = true
        core = DocumentModalViewCore(contentView: contentView, chrome: chrome)
        footerView = chrome.footerView
        loomView = core.makeLoomView(document: chrome.document, state: chrome.state, size: frame.size)
        super.init(frame: frame)
        configureDocumentModal()
    }

    required convenience init(frame: CGRect) {
        self.init(frame: frame, chrome: .init(document: ContainerLayout.document, state: [:], context: LoomUIContext(theme: .light, localize: { $0 })))
    }

    static func of(_ view: LoomHostView) -> LoomDocumentModalView? { view as? LoomDocumentModalView }

    func configurePlatformChrome() {}

    public override func hitTest(_ point: CGPoint) -> LoomHostView? {
        guard !isPassivePreview else { return nil }
        let hit = super.hitTest(point)
        return passesThrough(hit: hit) ? nil : hit
    }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        handleResize()
    }

    func fly(_ content: LoomHostView, to rect: CGRect) {}
    func fly(_ layer: SimpleLayer, from rect: CGRect, of source: LoomHostView, to destination: CGRect) {}
    public static func joinRunLoopCommit() {}
}
#endif
