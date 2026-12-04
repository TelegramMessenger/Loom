import LoomPlatform

public final class LoomMagnifyView: LoomPlatformView {
    public private(set) var magnify: CGFloat = 1
    public var maxMagnify: CGFloat = 8
    public var minMagnify: CGFloat = 1
    public private(set) var contentView: LoomPlatformView
    public var onMagnify: ((CGFloat) -> Void)?
    public var onSmartSize: ((CGSize) -> Void)?

    private var moveStart: CGPoint = .zero
    private var moveContentStart: CGPoint = .zero
    private var pendingMagnify: DispatchWorkItem?
    private var pendingSmart: DispatchWorkItem?
    private var lastMagnify: CGFloat = 1
    private var lastSmart: CGSize?
    #if os(iOS)
    var gesturesInstalled = false
    #endif

    public var contentSize: CGSize {
        didSet {
            if abs(oldValue.width - contentSize.width) > 1 || abs(oldValue.height - contentSize.height) > 1 {
                contentView.frame = focus(magnifiedSize)
            }
        }
    }

    public init(_ contentView: LoomPlatformView, contentSize: CGSize) {
        self.contentView = contentView
        self.contentSize = contentSize
        contentView.setFrameSize(contentSize)
        contentView.wantsLayer = true
        super.init(frame: .zero)
        wantsLayer = true
        backingLayer?.backgroundColor = .clear
        contentView.backingLayer?.backgroundColor = .clear
        addSubview(contentView)
        lastSmart = contentSize
    }

    required init?(coder: NSCoder) { fatalError() }

    public var contentFrame: CGRect {
        let f = contentView.frame
        return CGRect(x: f.minX / magnify, y: f.minY / magnify, width: f.width / magnify, height: f.height / magnify)
    }

    var magnifiedSize: CGSize {
        let s = backingScale
        return CGSize(width: loomFloorPixels(contentSize.width * magnify, scale: s), height: loomFloorPixels(contentSize.height * magnify, scale: s))
    }

    private func focus(_ size: CGSize) -> CGRect {
        CGRect(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2), width: size.width, height: size.height)
    }

    private func centered(_ size: CGSize) -> CGPoint {
        CGPoint(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2))
    }

    public func swapView(_ newView: LoomPlatformView) {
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
        add(magnify: 0.5, for: CGPoint(x: frame.width / 2, y: frame.height / 2), animated: true)
        reportMagnify(after: 0.2)
    }

    public func zoomOut() {
        add(magnify: -0.5, for: CGPoint(x: frame.width / 2, y: frame.height / 2), animated: true)
        reportMagnify(after: 0.2)
    }

    public func updateLayout(size: CGSize, animated: Bool) {
        let target = CGRect(origin: centered(contentView.frame.size), size: contentView.frame.size)
        setContentFrame(target, animated: animated)
    }

    func magnify(by delta: CGFloat, at location: CGPoint, phase: LoomInputEvent.Phase) {
        add(magnify: delta, for: location)
        if phase == .ended {
            reportSmart(magnifiedSize, after: 0.3)
            reportMagnify(after: 0.2)
        } else if phase == .began {
            pendingSmart?.cancel()
            pendingSmart = nil
        }
    }

    func smartMagnify(at location: CGPoint) {
        addSmart(for: location)
        reportSmart(magnifiedSize, after: 0.2)
        reportMagnify(after: 0.2)
    }

    public func addSmart(for location: CGPoint) {
        var factor = min(max(floor(frame.width / magnifiedSize.width), floor(frame.height / magnifiedSize.height)), 2)
        if magnify > 1 { factor = 1 - magnify }
        add(magnify: factor, for: location, animated: true)
    }

    public func add(magnify delta: CGFloat, for location: CGPoint, animated: Bool = false) {
        magnify = min(max(minMagnify, magnify + delta), maxMagnify)
        let point = origin(for: location, from: contentView.frame)
        let size = magnifiedSize
        let target = CGRect(x: point.x, y: point.y, width: size.width, height: size.height)
        setContentFrame(target, animated: animated)
    }

    private func origin(for location: CGPoint, from past: CGRect) -> CGPoint {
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

    func clamp(_ point: CGPoint, x: Bool = true, y: Bool = true) -> CGPoint {
        var p = point
        let size = magnifiedSize
        let s = backingScale
        if x { p.x = loomFloorPixels(max(min(0, p.x), p.x + (frame.width - (p.x + size.width))), scale: s) }
        if y { p.y = loomFloorPixels(max(min(0, p.y), p.y + (frame.height - (p.y + size.height))), scale: s) }
        return p
    }

    func beginDrag(at location: CGPoint) {
        moveStart = location
        moveContentStart = contentView.frame.origin
    }

    func endDrag() {
        moveStart = .zero
        moveContentStart = .zero
    }

    func drag(to current: CGPoint) {
        let size = magnifiedSize
        if moveStart.x == 0 || moveStart.y == 0 || (frame.width > size.width && frame.height > size.height) { return }
        let moved = clamp(CGPoint(x: moveContentStart.x + current.x - moveStart.x, y: moveContentStart.y + current.y - moveStart.y))
        var point = contentView.frame.origin
        if size.width > frame.width { point.x = moved.x }
        if size.height > frame.height { point.y = moved.y }
        contentView.setFrameOrigin(point)
    }

    private func reportMagnify(after delay: Double) {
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

    private func reportSmart(_ size: CGSize, after delay: Double) {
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

    func windowWillChange(to newWindow: LoomWindow?) {
        if newWindow == nil {
            pendingMagnify?.cancel()
            pendingMagnify = nil
            pendingSmart?.cancel()
            pendingSmart = nil
        }
    }
}
