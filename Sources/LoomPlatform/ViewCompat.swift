#if canImport(UIKit)
import UIKit

package enum LoomSubviewPosition {
    case above
    case below
}

extension UIView {
    package var wantsLayer: Bool {
        get { true }
        set {}
    }

    package var alphaValue: CGFloat {
        get { alpha }
        set { alpha = newValue }
    }

    package var needsLayout: Bool {
        get { layer.needsLayout() }
        set { if newValue { setNeedsLayout() } }
    }

    package var needsDisplay: Bool {
        get { layer.needsDisplay() }
        set { if newValue { setNeedsDisplay() } }
    }

    package var inLiveResize: Bool { false }

    package var userInterfaceLayoutDirection: UIUserInterfaceLayoutDirection {
        effectiveUserInterfaceLayoutDirection
    }

    package var isFlipped: Bool { true }

    package var isHiddenOrHasHiddenAncestor: Bool {
        isHidden || superview?.isHiddenOrHasHiddenAncestor == true
    }

    package var visibleRect: CGRect {
        var visible = bounds
        var ancestor = superview
        while let view = ancestor, !visible.isNull {
            if view.clipsToBounds || view is UIWindow {
                visible = visible.intersection(convert(view.bounds, from: view))
            }
            ancestor = view.superview
        }
        return visible.isNull ? .zero : visible
    }

    package func setFrameOrigin(_ origin: CGPoint) {
        frame.origin = origin
    }

    package func setFrameSize(_ size: CGSize) {
        frame.size = size
    }

    package func setBoundsOrigin(_ origin: CGPoint) {
        bounds.origin = origin
    }

    package func layoutSubtreeIfNeeded() {
        layoutIfNeeded()
    }

    package func addSubview(_ view: UIView, positioned place: LoomSubviewPosition, relativeTo other: UIView?) {
        switch (place, other) {
        case let (.above, other?): insertSubview(view, aboveSubview: other)
        case let (.below, other?): insertSubview(view, belowSubview: other)
        case (.above, nil): addSubview(view)
        case (.below, nil): insertSubview(view, at: 0)
        }
    }
}

extension UIView.AutoresizingMask {
    package static var width: UIView.AutoresizingMask { .flexibleWidth }
    package static var height: UIView.AutoresizingMask { .flexibleHeight }
    package static var minXMargin: UIView.AutoresizingMask { .flexibleLeftMargin }
}
#endif
