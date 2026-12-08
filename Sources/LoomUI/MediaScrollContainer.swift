import LoomPlatform
import LoomCore

final class LoomMediaScrollContainer: LoomPlatformView {
    final class Document: LoomPlatformView {
        weak var overlay: LoomPlatformView?
        var raised: LoomScrollRaisedView?
        var attachmentRaised: LoomScrollRaisedView?
        var followsRowOrder = false
        private var placingMedia = false
        private var restacking = false

        private var attachments: NSHashTable<LoomPlatformView>?

        func placeAttachment(_ view: LoomPlatformView) {
            guard attachments?.contains(view) != true else { return }
            addMedia(view, attachment: true)
        }

        func addMedia(_ view: LoomPlatformView, attachment: Bool = false) {
            placingMedia = true
            defer { placingMedia = false }
            if attachment {
                if attachments == nil { attachments = NSHashTable<LoomPlatformView>.weakObjects() }
                attachments?.add(view)
            }
            if followsRowOrder {
                if let ceiling = attachment ? attachmentMediaCeiling : rowMediaCeiling {
                    autoreleasepool { addSubview(view, positioned: .below, relativeTo: ceiling) }
                } else {
                    autoreleasepool { addSubview(view) }
                }
                return
            }
            if attachment, let overlay, overlay.superview === self {
                autoreleasepool { addSubview(view, positioned: .below, relativeTo: overlay) }
            } else if !attachment, let attachments, let first = subviews.first(where: { attachments.contains($0) }) {
                autoreleasepool { addSubview(view, positioned: .below, relativeTo: first) }
            } else if let raised, raised.superview === self {
                autoreleasepool { addSubview(view, positioned: .below, relativeTo: raised) }
            } else if let overlay, overlay.superview === self {
                autoreleasepool { addSubview(view, positioned: .below, relativeTo: overlay) }
            } else {
                autoreleasepool { addSubview(view) }
            }
        }

        func raisedLayer(owner: LoomView, scroll: Element) -> CALayer {
            raisedView(owner: owner, scroll: scroll, attachment: false).content
        }

        func raisedView(owner: LoomView, scroll: Element, attachment: Bool = false) -> LoomScrollRaisedView {
            if attachment {
                if let attachmentRaised, attachmentRaised.superview === self {
                    attachmentRaised.scroll = scroll
                    return attachmentRaised
                }
                let v = attachmentRaised ?? LoomScrollRaisedView(frame: bounds)
                v.isAttachment = true
                v.owner = owner
                v.scroll = scroll
                v.fit(bounds)
                attachmentRaised = v
                if let ceiling = raisedCeiling {
                    addSubview(v, positioned: .below, relativeTo: ceiling)
                } else {
                    addSubview(v)
                }
                return v
            }
            if let raised, raised.superview === self {
                raised.scroll = scroll
                return raised
            }
            let v = raised ?? LoomScrollRaisedView(frame: bounds)
            v.isAttachment = false
            v.owner = owner
            v.scroll = scroll
            v.fit(bounds)
            raised = v
            if let ceiling = rowRaisedOrderCeiling {
                addSubview(v, positioned: .below, relativeTo: ceiling)
            } else {
                addSubview(v)
            }
            return v
        }

        private var rowMediaCeiling: LoomPlatformView? {
            subviews.first { $0 === raised || attachments?.contains($0) == true || $0 === attachmentRaised || ($0 === overlay && overlay != nil) || $0 is LoomRaisedView }
        }

        private var attachmentMediaCeiling: LoomPlatformView? {
            subviews.first { $0 === attachmentRaised || ($0 === overlay && overlay != nil) || $0 is LoomRaisedView }
        }

        private var rowRaisedCeiling: LoomPlatformView? {
            subviews.first { attachments?.contains($0) == true || $0 === attachmentRaised || ($0 === overlay && overlay != nil) || $0 is LoomRaisedView }
        }

        private var raisedCeiling: LoomPlatformView? {
            subviews.first { $0 is LoomRaisedView || ($0 === overlay && overlay != nil) }
        }

        private var rowRaisedOrderCeiling: LoomPlatformView? {
            followsRowOrder ? rowRaisedCeiling : raisedCeiling
        }

        func follow(_ content: CALayer) {
            let followed = CGRect(origin: content.position, size: content.bounds.size)
            guard frame != followed else { return }
            frame = followed
            raised?.fit(bounds)
            attachmentRaised?.fit(bounds)
        }

        func pruneRaised(live: Bool, attachmentLive: Bool = false) {
            if let v = raised, !live, (v.content.sublayers ?? []).isEmpty {
                v.removeFromSuperview()
                raised = nil
            }
            if let v = attachmentRaised, !attachmentLive, (v.content.sublayers ?? []).isEmpty, v.subviews.isEmpty {
                v.removeFromSuperview()
                attachmentRaised = nil
            }
        }

        override func didAddSubview(_ subview: LoomPlatformView) {
            super.didAddSubview(subview)
            guard !placingMedia, !restacking, overlay != nil || raised != nil || attachmentRaised != nil,
                  subview !== raised, subview !== attachmentRaised, !(subview is LoomRaisedView) else { return }
            restacking = true
            defer { restacking = false }
            if let overlay, overlay.superview === self {
                if let top = subviews.first(where: { $0 is LoomRaisedView }) {
                    if let i = subviews.firstIndex(of: overlay), let j = subviews.firstIndex(of: top), i != j - 1 {
                        addSubview(overlay, positioned: .below, relativeTo: top)
                    }
                } else if subviews.last !== overlay {
                    addSubview(overlay, positioned: .above, relativeTo: nil)
                }
            }
            if let attachmentRaised, attachmentRaised.superview === self {
                if let ceiling = raisedCeiling {
                    if let i = subviews.firstIndex(of: attachmentRaised), let j = subviews.firstIndex(of: ceiling), i != j - 1 {
                        addSubview(attachmentRaised, positioned: .below, relativeTo: ceiling)
                    }
                } else if subviews.last !== attachmentRaised {
                    addSubview(attachmentRaised, positioned: .above, relativeTo: nil)
                }
            }
            guard let raised, raised.superview === self else { return }
            if let ceiling = rowRaisedOrderCeiling {
                guard let i = subviews.firstIndex(of: raised), let j = subviews.firstIndex(of: ceiling), i != j - 1 else { return }
                addSubview(raised, positioned: .below, relativeTo: ceiling)
            } else if subviews.last !== raised {
                addSubview(raised, positioned: .above, relativeTo: nil)
            }
        }
    }

    let document = Document()
    var followedOpacity: Float?

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        backingLayer?.masksToBounds = true
        document.wantsLayer = true
        addSubview(document)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var visibleMask: CALayer?

    func place(frame: CGRect, content: CALayer) {
        if self.frame != frame { self.frame = frame }
        document.follow(content)
        document.raised?.fit(document.bounds)
        document.attachmentRaised?.fit(document.bounds)
    }

    func clip(toVisible visible: CGRect?) {
        guard let layer = backingLayer else { return }
        guard let visible, !visible.contains(layer.bounds) else {
            if layer.mask != nil { layer.mask = nil }
            visibleMask = nil
            return
        }
        let mask = visibleMask ?? CALayer()
        visibleMask = mask
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = CGColor(gray: 0, alpha: 1)
        mask.frame = visible.isNull ? .zero : visible
        if layer.mask !== mask { layer.mask = mask }
        CATransaction.commit()
    }
}

extension LoomView {
    func mediaContainer(for e: Element, placed: inout Set<ObjectIdentifier>, attachment: Bool = false) -> (view: LoomMediaScrollContainer, content: CALayer)? {
        guard attachment || e.kind == .media || hostedViewsFollowScroll else { return nil }
        var p = e.parent
        while let x = p {
            if x.kind == .scroll {
                guard let s = x.renderObject as? ScrollLayer, !s.horizontal, s.superlayer != nil else { return nil }
                let id = ObjectIdentifier(x)
                if placed.contains(id), let c = mediaContainers[id] {
                    guard attachment || (mediaFollowsScroll && e.kind == .media) || hostedViewsFollowScroll else { return nil }
                    return (c, s.content)
                }
                guard attachment || (mediaFollowsScroll && e.kind == .media) || hostedViewsFollowScroll else { return nil }
                let container = mediaContainer(scroll: x, layer: s)
                if !placed.contains(id) {
                    placed.insert(id)
                    container.place(frame: mediaContainerFrame(x), content: s.content)
                    applyContainerScale(container, scroll: x)
                    clipMediaContainer(container, scroll: s)
                }
                return (container, s.content)
            }
            p = x.parent
        }
        return nil
    }
}

extension LoomView {
    func clipMediaContainer(_ container: LoomMediaScrollContainer, scroll: CALayer) {
        guard let space = container.backingLayer else { return }
        var visible: CGRect?
        var ancestor = scroll.superlayer
        while let layer = ancestor, layer !== renderer.root.superlayer {
            if layer.masksToBounds {
                let rect = layer.convert(layer.bounds, to: space)
                visible = visible.map { $0.intersection(rect) } ?? rect
            }
            ancestor = layer.superlayer
        }
        container.clip(toVisible: visible)
    }

    func mediaContainer(scroll x: Element, layer s: ScrollLayer) -> LoomMediaScrollContainer {
        let id = ObjectIdentifier(x)
        let container: LoomMediaScrollContainer
        if let c = mediaContainers[id] {
            container = c
        } else {
            container = LoomMediaScrollContainer(frame: .zero)
            container.document.followsRowOrder = liftedContentFollowsRow
            mediaContainers[id] = container
            addSubview(container)
            installMediaScrollOverlay(in: container)
        }
        if s.mirrorDocument !== container.document { s.mirrorDocument = container.document }
        return container
    }

    func scrollRaisedLayerHost(_ x: Element, attachment: Bool = false) -> LoomScrollRaisedView? {
        guard x.kind == .scroll, let s = x.renderObject as? ScrollLayer, !s.horizontal, s.superlayer != nil else { return nil }
        guard mediaFollowsScroll || hostedViewsFollowScroll else { return nil }
        let container = mediaContainer(scroll: x, layer: s)
        container.place(frame: mediaContainerFrame(x), content: s.content)
        applyContainerScale(container, scroll: x)
        return container.document.raisedView(owner: self, scroll: x, attachment: attachment)
    }

    func syncScrollRaised(animation: Double) {
        renderer.syncScrollRaised(animation: animation)
        for container in mediaContainers.values {
            let raised = container.document.raised
            let attachmentRaised = container.document.attachmentRaised
            guard raised != nil || attachmentRaised != nil else { continue }
            let scroll = raised?.scroll ?? attachmentRaised?.scroll
            let live = scroll.map { s in renderer.scrollRaised.values.contains { $0.scroll === s && !$0.isAttachment } } ?? false
            let attachmentLive = scroll.map { s in renderer.scrollRaised.values.contains { $0.scroll === s && $0.isAttachment } } ?? false
            if (live || attachmentLive), let scroll, let layer = scroll.renderObject as? ScrollLayer, layer.superlayer != nil {
                container.place(frame: mediaContainerFrame(scroll), content: layer.content)
                applyContainerScale(container, scroll: scroll)
            }
            container.document.pruneRaised(live: live, attachmentLive: attachmentLive)
        }
    }

    func installMediaScrollOverlay(in container: LoomMediaScrollContainer? = nil) {
        guard let overlay = mediaScrollOverlay, let container = container ?? mediaContainers.values.first else { return }
        container.document.overlay = overlay
        if overlay.superview !== container.document {
            container.document.addSubview(overlay)
        }
    }
}
