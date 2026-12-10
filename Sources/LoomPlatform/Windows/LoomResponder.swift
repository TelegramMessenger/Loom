#if os(Windows)
import Foundation

open class LoomResponder: NSObject {
    open weak var nextResponder: LoomResponder?

    public override init() {
        super.init()
    }

    open var acceptsFirstResponder: Bool { false }

    open func becomeFirstResponder() -> Bool { true }

    open func resignFirstResponder() -> Bool { true }

    open func mouseDown(with event: LoomInputEvent) { nextResponder?.mouseDown(with: event) }
    open func mouseDragged(with event: LoomInputEvent) { nextResponder?.mouseDragged(with: event) }
    open func mouseUp(with event: LoomInputEvent) { nextResponder?.mouseUp(with: event) }
    open func rightMouseDown(with event: LoomInputEvent) { nextResponder?.rightMouseDown(with: event) }
    open func mouseMoved(with event: LoomInputEvent) { nextResponder?.mouseMoved(with: event) }
    open func mouseExited(with event: LoomInputEvent) { nextResponder?.mouseExited(with: event) }
    open func scrollWheel(with event: LoomInputEvent) { nextResponder?.scrollWheel(with: event) }
    open func magnify(with event: LoomInputEvent) { nextResponder?.magnify(with: event) }
    open func rotate(with event: LoomInputEvent) { nextResponder?.rotate(with: event) }
    open func keyDown(with event: LoomInputEvent) { nextResponder?.keyDown(with: event) }
    open func keyUp(with event: LoomInputEvent) { nextResponder?.keyUp(with: event) }
}
#endif
