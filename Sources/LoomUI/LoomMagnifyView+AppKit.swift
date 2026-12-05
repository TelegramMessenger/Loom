#if os(macOS)
import LoomPlatform

extension LoomMagnifyView {
    public var mouseInContent: Bool {
        guard let window = window else { return false }
        return contentView.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, animated: false)
    }

    public override func magnify(with event: NSEvent) {
        add(magnify: event.magnification, for: convert(event.locationInWindow, from: nil))
        if event.phase == .ended {
            reportSmart(magnifiedSize, after: 0.3)
            reportMagnify(after: 0.2)
        } else if event.phase == .began {
            pendingSmart?.cancel()
            pendingSmart = nil
        }
    }

    public override func smartMagnify(with event: NSEvent) {
        addSmart(for: convert(event.locationInWindow, from: nil))
        reportSmart(magnifiedSize, after: 0.2)
        reportMagnify(after: 0.2)
    }

    public override func mouseDown(with event: NSEvent) {
        moveStart = convert(event.locationInWindow, from: nil)
        moveContentStart = contentView.frame.origin
    }

    public override func mouseUp(with event: NSEvent) {
        moveStart = .zero
        moveContentStart = .zero
        super.mouseUp(with: event)
    }

    public override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        let size = magnifiedSize
        if moveStart.x == 0 || moveStart.y == 0 || (frame.width > size.width && frame.height > size.height) { return }
        let current = convert(event.locationInWindow, from: nil)
        let moved = clamp(CGPoint(x: moveContentStart.x + current.x - moveStart.x, y: moveContentStart.y + current.y - moveStart.y))
        var point = contentView.frame.origin
        if size.width > frame.width { point.x = moved.x }
        if size.height > frame.height { point.y = moved.y }
        contentView.setFrameOrigin(point)
    }

    public override func scrollWheel(with event: NSEvent) {
        if magnify == minMagnify { super.scrollWheel(with: event) }
        if event.type == .smartMagnify || event.type == .magnify { return }
        let start = contentView.frame.origin
        let size = magnifiedSize
        let moved = clamp(CGPoint(x: start.x + event.scrollingDeltaX, y: start.y - event.scrollingDeltaY))
        var point = start
        if event.scrollingDeltaX != 0 && size.width > frame.width { point.x = moved.x }
        if event.scrollingDeltaY != 0 && size.height > frame.height { point.y = moved.y }
        if point == start { return }
        contentView.setFrameOrigin(point)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            pendingMagnify?.cancel()
            pendingMagnify = nil
            pendingSmart?.cancel()
            pendingSmart = nil
        }
    }

    func setContentFrame(_ frame: CGRect, animated: Bool) {
        if animated { contentView.animator().frame = frame } else { contentView.frame = frame }
    }
}
#endif
