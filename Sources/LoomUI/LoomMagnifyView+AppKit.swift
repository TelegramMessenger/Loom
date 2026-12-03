#if os(macOS)
import LoomPlatform

extension LoomMagnifyView {
    public var mouseInContent: Bool {
        guard let window = window else { return false }
        return contentView.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    func setContentFrame(_ frame: CGRect, animated: Bool) {
        if animated { contentView.animator().frame = frame } else { contentView.frame = frame }
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, animated: false)
    }

    public override func magnify(with event: NSEvent) {
        magnify(by: event.magnification, at: convert(event.locationInWindow, from: nil), phase: event.phase)
    }

    public override func smartMagnify(with event: NSEvent) {
        smartMagnify(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseDown(with event: NSEvent) {
        beginDrag(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseUp(with event: NSEvent) {
        endDrag()
        super.mouseUp(with: event)
    }

    public override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        drag(to: convert(event.locationInWindow, from: nil))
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
        windowWillChange(to: newWindow)
    }
}
#endif
