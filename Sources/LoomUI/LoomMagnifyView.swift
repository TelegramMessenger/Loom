import LoomPlatform

public final class LoomMagnifyView: NSView {
    public private(set) var magnify: CGFloat = 1
    public var maxMagnify: CGFloat = 8
    public var minMagnify: CGFloat = 1
    public private(set) var contentView: NSView
    public var onMagnify: ((CGFloat) -> Void)?
    public var onSmartSize: ((NSSize) -> Void)?

    var moveStart: NSPoint = .zero
    var moveContentStart: NSPoint = .zero
    var pendingMagnify: DispatchWorkItem?
    var pendingSmart: DispatchWorkItem?
    private var lastMagnify: CGFloat = 1
    private var lastSmart: NSSize?

    public var contentSize: NSSize {
        didSet {
            if abs(oldValue.width - contentSize.width) > 1 || abs(oldValue.height - contentSize.height) > 1 {
                contentView.frame = focus(magnifiedSize)
            }
        }
    }

    public init(_ contentView: NSView, contentSize: NSSize) {
        self.contentView = contentView
        self.contentSize = contentSize
        contentView.setFrameSize(contentSize)
        contentView.wantsLayer = true
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .clear
        contentView.layer?.backgroundColor = .clear
        addSubview(contentView)
        lastSmart = contentSize
    }

    required init?(coder: NSCoder) { fatalError() }

    public var contentFrame: NSRect {
        let f = contentView.frame
        return NSRect(x: f.minX / magnify, y: f.minY / magnify, width: f.width / magnify, height: f.height / magnify)
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    var magnifiedSize: NSSize {
        let s = scale
        return NSSize(width: loomFloorPixels(contentSize.width * magnify, scale: s), height: loomFloorPixels(contentSize.height * magnify, scale: s))
    }

    private func focus(_ size: NSSize) -> NSRect {
        NSRect(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2), width: size.width, height: size.height)
    }

    private func centered(_ size: NSSize) -> NSPoint {
        NSPoint(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2))
    }

    public func swapView(_ newView: NSView) {
        contentView.removeFromSuperview()
        newView.removeFromSuperview()
        contentView = newView
        addSubview(newView)
        resetMagnify()
    }

    public func resetMagnify() {
        magnify = 1
        contentView.setFrameSize(magnifiedSize)
        contentView.setFrameOrigin(centered(contentView.frame.size))
    }

    public func zoomIn() {
        add(magnify: 0.5, for: NSPoint(x: frame.width / 2, y: frame.height / 2), animated: true)
        reportMagnify(after: 0.2)
    }

    public func zoomOut() {
        add(magnify: -0.5, for: NSPoint(x: frame.width / 2, y: frame.height / 2), animated: true)
        reportMagnify(after: 0.2)
    }

    public func updateLayout(size: NSSize, animated: Bool) {
        let target = NSRect(origin: centered(contentView.frame.size), size: contentView.frame.size)
        if animated { contentView.animator().frame = target } else { contentView.frame = target }
    }

    public func addSmart(for location: NSPoint) {
        var factor = min(max(floor(frame.width / magnifiedSize.width), floor(frame.height / magnifiedSize.height)), 2)
        if magnify > 1 { factor = 1 - magnify }
        add(magnify: factor, for: location, animated: true)
    }

    public func add(magnify delta: CGFloat, for location: NSPoint, animated: Bool = false) {
        magnify = min(max(minMagnify, magnify + delta), maxMagnify)
        let point = origin(for: location, from: contentView.frame)
        let size = magnifiedSize
        let target = NSRect(x: point.x, y: point.y, width: size.width, height: size.height)
        if animated { contentView.animator().frame = target } else { contentView.frame = target }
    }

    private func origin(for location: NSPoint, from past: NSRect) -> NSPoint {
        let size = magnifiedSize
        let focused = centered(size)
        guard past.contains(location) else { return focused }
        var point = past.origin
        if size.width < frame.width {
            point.x = focused.x
        } else {
            point.x -= (size.width - past.width) * ((location.x - past.minX) / past.width)
            point = clamp(point, x: true, y: false)
        }
        if size.height < frame.height {
            point.y = focused.y
        } else {
            point.y -= (size.height - past.height) * ((location.y - past.minY) / past.height)
            point = clamp(point, x: false, y: true)
        }
        return point
    }

    func clamp(_ point: NSPoint, x: Bool = true, y: Bool = true) -> NSPoint {
        var p = point
        let size = magnifiedSize
        let s = scale
        if x { p.x = loomFloorPixels(max(min(0, p.x), p.x + (frame.width - (p.x + size.width))), scale: s) }
        if y { p.y = loomFloorPixels(max(min(0, p.y), p.y + (frame.height - (p.y + size.height))), scale: s) }
        return p
    }

    func reportMagnify(after delay: Double) {
        pendingMagnify?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingMagnify = nil
            guard self.magnify != self.lastMagnify else { return }
            self.lastMagnify = self.magnify
            self.onMagnify?(self.magnify)
        }
        pendingMagnify = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func reportSmart(_ size: NSSize, after delay: Double) {
        pendingSmart?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSmart = nil
            guard size != self.lastSmart else { return }
            self.lastSmart = size
            self.onSmartSize?(size)
        }
        pendingSmart = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
