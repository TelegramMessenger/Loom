#if os(macOS)
import LoomPlatform

extension LoomNavigationStage {
    public override var isFlipped: Bool { true }
    public override var wantsDefaultClipping: Bool { false }

    static func pageSizeAnimation(from bounds: CGRect, to target: CGRect) -> (keyPath: String, from: NSValue, to: NSValue) {
        ("bounds", NSValue(rect: bounds), NSValue(rect: target))
    }
}

extension LoomNavigationController {
    static func focusedView(in window: NSWindow) -> NSView? {
        var view = window.firstResponder as? NSView
        if let editor = view as? NSTextView, editor.isFieldEditor {
            view = editor.delegate as? NSView
        }
        return view
    }
}
#endif
