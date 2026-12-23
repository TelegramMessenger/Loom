import AppKit
import LoomCore

extension NSResponder: LoomFocusTarget {}
extension NSView: LoomHost {
    public var childHosts: [LoomHost] { subviews }
}
extension NSWindow: LoomHostWindow {
    public var focusTarget: LoomFocusTarget? { firstResponder }
}
extension CALayer: LoomHostLayer {}

public extension LoomHost {
    var appKitView: NSView? { self as? NSView }
}

public extension LoomHostLayer {
    var appKitLayer: CALayer? { self as? CALayer }
}

public extension Element {
    var appKitLayer: CALayer? { renderObject as? CALayer }
}

public extension NSWindow {
    @_disfavoredOverload @discardableResult
    func makeFirstResponder(_ target: LoomFocusTarget?) -> Bool { makeFirstResponder(target as? NSResponder) }
}

public final class LoomOffscreenWindow {
    private let window: NSWindow

    public init(size: CGSize) {
        NSApplication.shared.setActivationPolicy(.accessory)
        window = NSWindow(contentRect: CGRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    public func show() { window.orderFrontRegardless() }
    public func close() { window.close() }

    public func host(_ view: LoomHost?, size: CGSize? = nil) {
        if let size { window.setContentSize(size) }
        window.contentView = view?.appKitView
    }
}
