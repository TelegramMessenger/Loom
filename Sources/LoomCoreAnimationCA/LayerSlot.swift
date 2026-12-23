import AppKit
import LoomCore

package protocol LoomSlotField: AnyObject {
    var onScroll: ((NSEvent) -> Void)? { get }
    func mouseDown(at point: CGPoint)
    func mouseUp(at point: CGPoint)
    func accessibilityChildren(parent: Any) -> [Any]
}

package final class LoomNativeContainerView: NSView {
    let content: NSView?
    var resized: ((CGSize) -> Void)?
    var moved: ((Bool) -> Void)?
    package fileprivate(set) weak var surface: LoomPresentationSlot?
    private var mounted: LoomPresentationSlot?

    package override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        mounted = superview != nil && surface?.retainWhilePresented == true ? surface : nil
    }

    package override func mouseMoved(with event: NSEvent) {
        if let surface { surface.moved?(event) } else { super.mouseMoved(with: event) }
    }

    package override func mouseEntered(with event: NSEvent) {
        if let surface { surface.moved?(event) } else { super.mouseEntered(with: event) }
    }

    package override func mouseExited(with event: NSEvent) {
        if let surface { surface.exited?(event) } else { super.mouseExited(with: event) }
    }

    package override func cursorUpdate(with event: NSEvent) {
        if let cursor = surface?.cursor { cursor() } else { super.cursorUpdate(with: event) }
    }

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { mounted = nil } else if surface?.retainWhilePresented == true { mounted = surface }
        moved?(true)
    }
    package override func setFrameOrigin(_ point: NSPoint) {
        let changed = point != frame.origin
        super.setFrameOrigin(point)
        if changed { moved?(false) }
    }
    var passThroughBackground = false
    var ignoreHits = false
    let takesHits: Bool
    var usesFlippedCoordinates = true
    var accepts: ((CGPoint) -> Bool)?
    package weak var field: LoomSlotField?
    var press: ((NSEvent) -> Void)?
    var zoom: ((NSEvent) -> Bool)?
    package override func mouseDown(with event: NSEvent) {
        if let field { field.mouseDown(at: convert(event.locationInWindow, from: nil)) }
        else if let press { press(event) }
        else { super.mouseDown(with: event) }
    }
    package override func mouseUp(with event: NSEvent) {
        if let field { field.mouseUp(at: convert(event.locationInWindow, from: nil)) }
        else if let release = surface?.release { release(event) }
        else { super.mouseUp(with: event) }
    }
    package override func scrollWheel(with event: NSEvent) {
        guard surface?.blocksScroll != true else { return }
        if let scroll = field?.onScroll { scroll(event) } else { super.scrollWheel(with: event) }
    }
    package override func accessibilityChildren() -> [Any]? {
        field?.accessibilityChildren(parent: self) ?? super.accessibilityChildren()
    }
    package override func magnify(with event: NSEvent) {
        if zoom?(event) != true { super.magnify(with: event) }
    }
    private(set) var mirror = CGPoint(x: 1, y: 1)

    init(_ content: NSView?, takesHits: Bool) {
        self.content = content
        self.takesHits = takesHits
        super.init(frame: content?.frame ?? .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        if let content {
            content.frame = bounds
            addSubview(content)
        }
    }

    package required init?(coder: NSCoder) { fatalError() }

    package override var isFlipped: Bool { usesFlippedCoordinates }
    package override var wantsUpdateLayer: Bool { true }
    package override func hitTest(_ point: NSPoint) -> NSView? {
        if ignoreHits || surface?.passive == true { return nil }
        if let accepts { return accepts(point) ? self : nil }
        guard takesHits, let target = super.hitTest(point) else { return nil }
        if let route = surface?.route { return route(target, point) }
        return passThroughBackground && target === self ? nil : target
    }

    package override func setFrameSize(_ newSize: NSSize) {
        let previous = frame.size
        super.setFrameSize(newSize)
        if previous != newSize { surface?.resize(from: previous) }
        resized?(newSize)
        if let content, content.frame != bounds { content.frame = bounds }
        applyMirror()
    }

    package override func updateLayer() {
        super.updateLayer()
        applyMirror()
    }

    package func setMirror(_ value: CGPoint) {
        guard value != mirror else { return }
        mirror = value
        applyMirror()
    }

    private func applyMirror() {
        guard let layer else { return }
        let x = bounds.width * (0.5 - layer.anchorPoint.x), y = bounds.height * (0.5 - layer.anchorPoint.y)
        let transform = mirror == CGPoint(x: 1, y: 1) ? CATransform3DIdentity
            : CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), mirror.x, mirror.y, 1), -x, -y, 0)
        guard !CATransform3DEqualToTransform(layer.sublayerTransform, transform) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        CATransaction.commit()
    }
}

open class LoomLayerSlot {
    package let slotView: LoomNativeContainerView
    public var view: NSView { slotView }
    package var passThroughBackground: Bool {
        get { slotView.passThroughBackground }
        set { slotView.passThroughBackground = newValue }
    }
    package var ignoreHits: Bool {
        get { slotView.ignoreHits }
        set { slotView.ignoreHits = newValue }
    }

    package func bind(_ field: LoomSlotField) {
        slotView.field = field
        slotView.setAccessibilityElement(false)
    }

    public func interaction(accepts: @escaping (CGPoint) -> Bool, press: @escaping (NSEvent) -> Void, zoom: @escaping (NSEvent) -> Bool) {
        slotView.accepts = accepts
        slotView.press = press
        slotView.zoom = zoom
    }

    public var onResize: ((CGSize) -> Void)? {
        get { slotView.resized }
        set { slotView.resized = newValue }
    }
    public var onMove: ((Bool) -> Void)? {
        get { slotView.moved }
        set { slotView.moved = newValue }
    }

    public init(content: NSView? = nil, flipped: Bool = true, interactive: Bool = false) {
        slotView = LoomNativeContainerView(content, takesHits: interactive)
        slotView.usesFlippedCoordinates = flipped
    }
}

private final class LoomExitMonitor: LoomEventMonitor {
    private weak var target: NSView?
    private let area: NSTrackingArea

    init(_ target: NSView, owner: NSView) {
        self.target = target
        area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow], owner: owner, userInfo: nil)
        target.addTrackingArea(area)
    }

    func cancel() { target?.removeTrackingArea(area) }
}

open class LoomPresentationSlot: LoomLayerSlot {
    open var retainWhilePresented: Bool { false }
    open var passive: Bool { false }
    open var blocksScroll: Bool { false }
    public var moved: ((NSEvent) -> Void)?
    public var exited: ((NSEvent) -> Void)?
    public var cursor: (() -> Void)?
    public var release: ((NSEvent) -> Void)?
    public var press: ((NSEvent) -> Void)? {
        get { slotView.press }
        set { slotView.press = newValue }
    }
    public var frame: CGRect {
        get { view.frame }
        set { view.frame = newValue }
    }
    public var bounds: CGRect { view.bounds }
    public var layer: CALayer? { view.layer }
    public var window: NSWindow? { view.window }

    public init(frame: CGRect) {
        super.init(interactive: true)
        view.frame = frame
        view.setAccessibilityElement(false)
        slotView.surface = self
    }

    package func trackExit(of target: NSView) -> LoomEventMonitor { LoomExitMonitor(target, owner: view) }
    open func resize(from previous: CGSize) {}
    public var route: ((NSView, CGPoint) -> NSView?)?
}
