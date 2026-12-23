import Foundation
import LoomCore
import LoomGeometry

extension LoomView {
    static let installScrollLibrary: Void = {
        LoomStandardLibrary.pluginActions["scroll.to"] = { args, call in
            guard let view = call.origin as? LoomView, let request = LoomScrollRequest.parseScrollTo(args) else { return }
            view.requestScroll(request)
        }
        LoomStandardLibrary.pluginActions["scroll.by"] = { args, call in
            guard let view = call.origin as? LoomView, let request = LoomScrollRequest.parseScrollBy(args) else { return }
            view.requestScroll(request)
        }
        LoomStandardLibrary.pluginActions["scroll.toOffset"] = { args, call in
            guard let view = call.origin as? LoomView, let request = LoomScrollRequest.parseScrollToOffset(args) else { return }
            view.requestScroll(request)
        }
        LoomStandardLibrary.pluginActions["scroll.reveal"] = { args, call in
            guard let view = call.origin as? LoomView, let request = LoomScrollRequest.parseScrollReveal(args) else { return }
            view.requestScroll(request)
        }
    }()

    func requestScroll(_ request: LoomScrollRequest) {
        scrollRequests.append(request)
        loomRuntimeNeedsFlush(runtime)
    }

    func performScrollRequests() {
        let requests = scrollRequests
        scrollRequests.removeAll()
        guard !requests.isEmpty else { return }
        updateNow()
        for request in requests { performScroll(request) }
    }

    private func performScroll(_ request: LoomScrollRequest) {
        var found = element(id: request.id)
        var row: Element?
        while found == nil, let created = runtime.realizeRow(withId: request.id, in: row) {
            updateNow()
            found = element(id: request.id)
            row = created
        }
        guard let target = found, !target.style.hidden else { return }
        if runtime.hasPagers, let page = target.hiddenPage, page.awaitsLayout || layoutEngine.holdsLayout(in: page) {
            layoutEngine.layOutHiddenPages(around: target) { layOutHeldChanges() }
        }
        guard let destination = request.destination(from: target, frame: { absoluteFrame($0) }) else { return }
        scrollAxis(destination.scroll, to: destination.offset, animated: request.animated)
        if destination.sticksToBottom { destination.scroll.sticksToBottom = true }
    }

    func scrollAxis(_ scroll: Element, to offset: CGFloat, animated: Bool) {
        if scroll.kind == .hscroll {
            let current = scroll.scrollOffset.x
            let target = LoomScrollTargeting.clampedOffset(offset, contentLength: scroll.contentSize.width, viewportLength: scroll.frame.width)
            if !scroll.isPager {
                if !animated {
                    (scroll.renderObject as? ScrollLayer)?.cancelReveal()
                } else if target != current {
                    scroll.revealAnimationFrom = visualScrollOffset(of: scroll).x
                }
            }
            self.scroll(scroll, byX: target - current)
        } else {
            self.scroll(scroll, toOffset: offset, animated: animated)
        }
    }
}
