#if os(macOS)
import LoomPlatform

extension LoomSectionView {
    public override var isFlipped: Bool { true }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if newWindow == nil { paging.reset() }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.handleScrollEvent(event) ? nil : event
        }
    }

    public override func resizeSubviews(withOldSize oldSize: CGSize) {
        layoutPages()
    }

    func removeScrollMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
#endif
