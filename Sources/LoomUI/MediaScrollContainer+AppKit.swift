#if os(macOS)
import LoomPlatform

extension LoomMediaScrollContainer {
    func hideCarouselFromAccessibility() { setAccessibilityChildren([]) }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: CGPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
    override func isAccessibilityElement() -> Bool { false }
}

extension LoomMediaScrollContainer.Document {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: CGPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
    override func isAccessibilityElement() -> Bool { false }
}
#endif
