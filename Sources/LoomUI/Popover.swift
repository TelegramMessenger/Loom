import AppKit
import LoomCore
import LoomLayoutPlans

extension LoomView {
    fileprivate func visiblePopoverAnchor(_ id: String) -> CGRect? {
        guard !isHiddenOrHasHiddenAncestor, let target = element(id: id), !target.style.hidden else { return nil }
        var frame = rect(of: target).intersection(visibleRect)
        var ancestor = target.parent
        while let parent = ancestor {
            if parent.style.hidden { return nil }
            if parent.kind.isScroll || (parent.style.clip && !parent.kind.isTransparent) {
                frame = frame.intersection(rect(of: parent))
            }
            ancestor = parent.parent
        }
        return frame.isEmpty ? nil : frame
    }

    @discardableResult
    public func presentPopover(_ content: LoomView, at id: String, size: CGSize, edge: LoomPopoverEdge = .below,
                               arrow: Bool = true, transient: Bool = true, closeOnMouseExit: Bool = false, animated: Bool = true) -> LoomModalView? {
        guard let parent = window?.contentView, !isDescendant(of: content), content.superview == nil,
              visiblePopoverAnchor(id) != nil,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        anchoredPopover?.close(.noneDelayed(0))
        let anchor = LoomPopoverAnchor(source: self, id: id, edge: edge, arrow: arrow, transient: transient)
        var style = LoomModalView.Style(dim: nil, background: content.theme.color(nil, default: "background"), cornerRadius: 10)
        style.anchor = anchor
        let modal = LoomModalView.present(content, size: size, in: parent, style: style, appear: .alpha, animated: animated)
        guard modal.isPresented else { return nil }
        anchoredPopover = modal
        anchor.observe(modal, closeOnMouseExit: closeOnMouseExit)
        return modal
    }
}

public enum LoomPopoverEdge: String {
    case above, below, left, right
}

final class LoomPopoverAnchor {
    weak var source: LoomView?
    let id: String
    let edge: LoomPopoverEdge
    let arrow: Bool
    let transient: Bool
    private var scroll: Int?
    private var resign: NSObjectProtocol?
    private(set) var pointer: LoomLayerHost?

    init(source: LoomView, id: String, edge: LoomPopoverEdge, arrow: Bool, transient: Bool) {
        self.source = source
        self.id = id
        self.edge = edge
        self.arrow = arrow
        self.transient = transient
    }

    private(set) var exitArea: NSTrackingArea?

    func observe(_ modal: LoomModalView, closeOnMouseExit: Bool) {
        if closeOnMouseExit {
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow], owner: modal.view, userInfo: nil)
            modal.containerView.addTrackingArea(area)
            exitArea = area
        }
        scroll = source?.addScrollObserver(strips: true) { [weak modal] _ in modal?.refreshAnchor() }
        if transient, let window = modal.window {
            resign = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak modal] _ in
                modal?.close(.noneDelayed(0))
            }
        }
    }

    func detach() {
        if let scroll { source?.removeScrollObserver(scroll) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        exitArea = nil
        scroll = nil
        resign = nil
    }

    deinit { detach() }

    func frame(in modal: LoomModalView, size: CGSize) -> CGRect? {
        guard let source, source.window != nil, source.window === modal.window,
              let rect = source.visiblePopoverAnchor(id) else { return nil }
        let anchor = modal.view.convert(rect, from: source).intersection(modal.bounds)
        guard !anchor.isEmpty else { return nil }
        let plan = LoomModalView.floatingLayout.evaluate("popover", [
            .double(modal.bounds.width), .double(modal.bounds.height), .double(size.width), .double(size.height),
            .double(anchor.minX), .double(anchor.minY), .double(anchor.width), .double(anchor.height),
            .string(edge.rawValue), .int(arrow ? 8 : 0), .double(modal.style.cornerRadius)
        ])
        let body = plan.frame("body")
        guard body.width >= 2, body.height >= 2 else { return nil }
        if arrow, let content = modal.content as? LoomView {
            let frame = plan.frame("arrow")
            let side = plan.layoutName("edge")
            if pointer == nil {
                let host = LoomLayerHost(document: LoomPlans.floating, theme: content.theme, initialState: ["edge": .string(side)],
                                         size: frame.size, trust: .app, scale: modal.window?.backingScaleFactor)
                modal.containerView.layer?.addSublayer(host.layer)
                pointer = host
            }
            if let pointer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                pointer.layer.position = CGPoint(x: frame.minX - body.minX, y: frame.minY - body.minY)
                pointer.size = frame.size
                pointer.set("edge", .string(side))
                pointer.updateNow()
                CATransaction.commit()
            }
        }
        return body
    }
}
