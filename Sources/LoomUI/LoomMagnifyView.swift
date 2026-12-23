import AppKit
import LoomCore

public final class LoomMagnifyView: NSView {
    private var model: LoomMagnifyModel
    public private(set) var contentView: NSView
    public var onLayout: (() -> Void)?
    public var onRelease: ((NSEvent) -> Void)?
    public var onMagnify: ((CGFloat) -> Void)?
    public var onSmartSize: ((NSSize) -> Void)?

    private var pendingMagnify: DispatchWorkItem?
    private var pendingSmart: DispatchWorkItem?

    public var magnify: CGFloat { model.magnify }

    public var maxMagnify: CGFloat {
        get { model.maximum }
        set { model.maximum = newValue }
    }

    public var minMagnify: CGFloat {
        get { model.minimum }
        set { model.minimum = newValue }
    }

    public var contentSize: NSSize {
        get { model.contentSize }
        set { if model.resize(to: newValue) { contentView.frame = model.centered(in: canvas) } }
    }

    public init(_ contentView: NSView, contentSize: NSSize) {
        self.contentView = contentView
        model = LoomMagnifyModel(contentSize: contentSize)
        contentView.setFrameSize(contentSize)
        contentView.wantsLayer = true
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .clear
        contentView.layer?.backgroundColor = .clear
        addSubview(contentView)
    }

    required init?(coder: NSCoder) { fatalError() }

    public var contentFrame: NSRect { model.unmagnified(contentView.frame) }

    public var mouseInContent: Bool {
        guard let window = window else { return false }
        return contentView.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private var canvas: LoomMagnifyModel.Canvas {
        LoomMagnifyModel.Canvas(size: frame.size, scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    public func swapView(_ newView: NSView) {
        contentView.removeFromSuperview()
        newView.removeFromSuperview()
        contentView = newView
        addSubview(newView)
        resetMagnify()
    }

    public func resetMagnify() {
        cancelSmart()
        model.reset()
        contentView.frame = model.centered(in: canvas)
    }

    public func zoomIn() { zoomAroundCenter(by: LoomMagnifyModel.step) }

    public func zoomOut() { zoomAroundCenter(by: -LoomMagnifyModel.step) }

    private func zoomAroundCenter(by delta: CGFloat) {
        add(magnify: delta, for: NSPoint(x: frame.width / 2, y: frame.height / 2), animated: true)
        reportMagnify()
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, animated: false)
        onLayout?()
    }

    public func updateLayout(size: NSSize, animated: Bool) {
        if let target = model.layout(size, content: contentView.frame.size) { place(target, animated: animated) }
    }

    private func place(_ target: NSRect, animated: Bool) {
        if animated { contentView.animator().frame = target } else { contentView.frame = target }
    }

    public override func magnify(with event: NSEvent) {
        add(magnify: event.magnification, for: convert(event.locationInWindow, from: nil))
        switch LoomMagnifyModel.pinchReport(event.eventPhase) {
        case .schedule:
            reportSmart(after: LoomMagnifyModel.pinchSizeDelay)
            reportMagnify()
        case .cancelSize:
            cancelSmart()
        case .none:
            break
        }
    }

    public override func smartMagnify(with event: NSEvent) {
        addSmart(for: convert(event.locationInWindow, from: nil))
        reportSmart(after: LoomMagnifyModel.reportDelay)
        reportMagnify()
    }

    public func addSmart(for location: NSPoint) {
        add(magnify: model.smartStep(in: canvas), for: location, animated: true)
    }

    public func add(magnify delta: CGFloat, for location: NSPoint, animated: Bool = false) {
        if let target = model.zoom(by: delta, at: location, from: contentView.frame, in: canvas) { place(target, animated: animated) }
    }

    public override func mouseDown(with event: NSEvent) {
        model.press(at: convert(event.locationInWindow, from: nil), content: contentView.frame.origin)
    }

    public override func mouseUp(with event: NSEvent) {
        model.release()
        if let onRelease { onRelease(event) } else { super.mouseUp(with: event) }
    }

    public override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        move(to: model.dragged(contentView.frame.origin, to: convert(event.locationInWindow, from: nil), in: canvas))
    }

    public override func scrollWheel(with event: NSEvent) {
        switch model.wheel(event) {
        case .ignore:
            break
        case let .zoom(delta):
            add(magnify: delta, for: convert(event.locationInWindow, from: nil))
            reportMagnify()
        case let .scroll(forwards, pans):
            if forwards { super.scrollWheel(with: event) }
            if pans { move(to: model.scrolled(contentView.frame.origin, by: event, in: canvas)) }
        }
    }

    private func move(to origin: NSPoint) {
        if origin != contentView.frame.origin { contentView.setFrameOrigin(origin) }
    }

    private func reportMagnify() {
        pendingMagnify?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingMagnify = nil
            if let magnify = self.model.takeMagnify() { self.onMagnify?(magnify) }
        }
        pendingMagnify = item
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomMagnifyModel.reportDelay, execute: item)
    }

    private func reportSmart(after delay: Double) {
        cancelSmart()
        let size = model.magnifiedSize(scale: canvas.scale)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSmart = nil
            if let size = self.model.takeSize(size) { self.onSmartSize?(size) }
        }
        pendingSmart = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelSmart() {
        pendingSmart?.cancel()
        pendingSmart = nil
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            pendingMagnify?.cancel()
            pendingMagnify = nil
            cancelSmart()
        }
    }
}
