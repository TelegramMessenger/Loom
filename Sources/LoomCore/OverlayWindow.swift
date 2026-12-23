import Foundation

package protocol OverlayViewHost: AnyObject {
    associatedtype View: AnyObject
    associatedtype Window: AnyObject
    var frame: CGRect { get set }
    var superview: View? { get }
    var subviews: [View] { get }
    var window: Window? { get }
    func overlayPlaceholder() -> View
    func attachToOverlay(_ view: View)
    func restoreFromOverlay(_ view: View, above sibling: View?)
    func removeFromSuperview()
}

package protocol OverlayWindowHost: AnyObject {
    associatedtype Content: AnyObject
    associatedtype Target: AnyObject
    var contentView: Content? { get set }
    func disableScreenUpdatesUntilFlush()
    func orderFrontRegardless()
    func orderOverlay(above window: Target)
    func takeOverlayKey()
}

package final class OverlayPresentation<View: OverlayViewHost, Window: OverlayWindowHost>
where View.View == View, View.Window == Window, Window.Content == View, Window.Target == Window {
    package let content: View
    package let window: Window
    private var borrowed = BorrowedViews<View, Window>()

    package init(content: View, window: Window) {
        self.content = content
        self.window = window
    }

    package func show(above target: Window?, takesKey: Bool) {
        window.disableScreenUpdatesUntilFlush()
        if let target { window.orderOverlay(above: target) }
        else { window.orderFrontRegardless() }
        if takesKey { window.takeOverlayKey() }
    }

    package func borrow(_ hosted: View, at frame: CGRect) {
        if !borrowed.contains(hosted) {
            let contentWindow = hosted.window.flatMap { $0.contentView === hosted ? $0 : nil }
            borrowed.borrow(hosted, frame: hosted.frame, home: hosted.superview, siblings: hosted.superview?.subviews ?? [], window: contentWindow)
            if let contentWindow { contentWindow.contentView = hosted.overlayPlaceholder() }
        }
        if hosted.superview !== content { content.attachToOverlay(hosted) }
        hosted.frame = frame
    }

    package var lastFirst: [View] { borrowed.lastFirst }

    package func release(_ hosted: View) {
        if borrowed.release(hosted) { hosted.removeFromSuperview() }
    }

    package func giveBack(_ hosted: View) {
        guard let (place, frame) = borrowed.giveBack(hosted, siblings: \.subviews) else { return }
        switch place {
        case let .content(window):
            window.disableScreenUpdatesUntilFlush()
            hosted.removeFromSuperview()
            window.contentView = hosted
            return
        case .nowhere:
            hosted.removeFromSuperview()
            return
        case let .above(sibling, home): home.restoreFromOverlay(hosted, above: sibling)
        case let .bottom(home): home.restoreFromOverlay(hosted, above: nil)
        }
        hosted.frame = frame
    }
}
