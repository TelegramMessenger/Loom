import AppKit
import LoomCore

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
        if found == nil, runtime.realizeRow(withId: request.id) != nil {
            updateNow()
            found = element(id: request.id)
        }
        guard let target = found, !target.style.hidden else { return }
        if runtime.hasPagers, let page = target.hiddenPage, page.awaitsLayout || layoutEngine.holdsLayout(in: page) {
            layoutEngine.layOutHiddenPages(around: target) { layOutHeldChanges() }
        }
        switch request.target {
        case let .offset(offset):
            guard target.kind.isScroll else { return }
            scrollAxis(target, to: target.leadingScrollOffset(offset), animated: request.animated)
        case let .by(delta):
            guard target.kind.isScroll else { return }
            let current = target.kind == .hscroll ? target.leadingScrollOffset(target.scrollOffset.x) : target.scrollOffset.y
            scrollAxis(target, to: target.leadingScrollOffset(current + delta), animated: request.animated)
        case let .reveal(gap): revealRow(target, gap: gap, animated: request.animated)
        case let .anchor(anchor, offset):
            if target.kind.isScroll {
                scrollToEdge(target, anchor: anchor, animated: request.animated)
            } else {
                scrollToElement(target, anchor: anchor, offset: offset, animated: request.animated)
            }
        }
    }

    private func revealRow(_ row: Element, gap: CGFloat, animated: Bool) {
        var ancestor = row.layoutParent
        while let parent = ancestor, parent.kind != .scroll { ancestor = parent.layoutParent }
        guard let scroll = ancestor,
              let target = LoomScrollTargeting.revealRowOffset(
                rowFrame: absoluteFrame(row),
                viewportFrame: absoluteFrame(scroll),
                scrollOffsetY: scroll.scrollOffset.y,
                insetTop: scroll.contentInsetTop,
                insetBottom: scroll.contentInsetBottom,
                gap: gap
              ) else { return }
        scrollAxis(scroll, to: target, animated: animated)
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

    private func scrollToEdge(_ scroll: Element, anchor: String, animated: Bool) {
        let end = LoomScrollTargeting.isEndAnchor(anchor)
        if scroll.kind == .hscroll {
            scrollAxis(scroll, to: scroll.leadingScrollOffset(end ? max(0, scroll.contentSize.width - scroll.frame.width) : 0), animated: animated)
        } else {
            scrollAxis(scroll, to: end ? scroll.maxScrollOffset : 0, animated: animated)
            if end { scroll.sticksToBottom = true }
        }
    }

    private func scrollToElement(_ e: Element, anchor: String, offset: CGFloat, animated: Bool) {
        var p = e.layoutParent
        while let x = p, !x.kind.isScroll { p = x.layoutParent }
        guard let scroll = p,
              let target = LoomScrollTargeting.elementTargetOffset(
                elementFrame: absoluteFrame(e),
                viewportFrame: absoluteFrame(scroll),
                scrollOffset: scroll.scrollOffset,
                viewportSize: scroll.frame.size,
                insetTop: scroll.contentInsetTop,
                insetBottom: scroll.contentInsetBottom,
                horizontal: scroll.kind == .hscroll,
                rightToLeft: scroll.rightToLeft,
                isPager: scroll.isPager,
                anchor: anchor,
                offset: offset
              ) else { return }
        scrollAxis(scroll, to: target, animated: animated)
    }
}
