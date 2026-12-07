#if os(iOS)
import UIKit
import LoomCore
import LoomPlatform

final class LoomInvertExemptionClipView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError()
    }
}

final class LoomInvertExemptionView: UIView {
    private static let maxMirrorDepth = 8
    private static let maxMirrorLayers = 64
    private static let disabledActions: [String: CAAction] = [
        "bounds": NSNull(),
        "position": NSNull(),
        "anchorPoint": NSNull(),
        "transform": NSNull(),
        "sublayers": NSNull(),
        "contents": NSNull(),
        "opacity": NSNull(),
        "backgroundColor": NSNull(),
        "cornerRadius": NSNull(),
        "borderWidth": NSNull(),
        "borderColor": NSNull(),
    ]

    weak var element: Element?

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIgnoresInvertColors = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        clipsToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    func syncLayer(from source: CALayer?, mirrorsContents: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if mirrorsContents, let source {
            Self.applyVisualProperties(from: source, to: layer)
            var budget = Self.maxMirrorLayers
            Self.mirrorSublayers(from: source, into: layer, depth: 0, budget: &budget)
        } else {
            layer.contents = nil
            layer.backgroundColor = nil
            layer.cornerRadius = 0
            layer.borderWidth = 0
            layer.borderColor = nil
            layer.masksToBounds = false
            layer.opacity = 1
            layer.sublayers = nil
        }
        CATransaction.commit()
    }

    private static func applyVisualProperties(from source: CALayer, to target: CALayer) {
        target.contents = source.contents
        target.contentsGravity = source.contentsGravity
        target.contentsScale = source.contentsScale
        target.contentsRect = source.contentsRect
        target.contentsCenter = source.contentsCenter
        target.cornerRadius = source.cornerRadius
        target.maskedCorners = source.maskedCorners
        target.masksToBounds = source.masksToBounds
        target.opacity = source.opacity
        target.backgroundColor = source.backgroundColor
        target.borderWidth = source.borderWidth
        target.borderColor = source.borderColor
        if let shapeSource = source as? CAShapeLayer, let shapeTarget = target as? CAShapeLayer {
            shapeTarget.path = shapeSource.path
            shapeTarget.fillColor = shapeSource.fillColor
            shapeTarget.strokeColor = shapeSource.strokeColor
            shapeTarget.lineWidth = shapeSource.lineWidth
            shapeTarget.lineCap = shapeSource.lineCap
            shapeTarget.lineJoin = shapeSource.lineJoin
            shapeTarget.fillRule = shapeSource.fillRule
        }
    }

    private static func mirrorSublayers(from source: CALayer, into target: CALayer, depth: Int, budget: inout Int) {
        guard depth < maxMirrorDepth, budget > 0, let sourceChildren = source.sublayers, !sourceChildren.isEmpty else {
            target.sublayers = nil
            return
        }
        var mirrored: [CALayer] = []
        mirrored.reserveCapacity(min(sourceChildren.count, budget))
        for child in sourceChildren {
            guard budget > 0 else { break }
            if child.isHidden || child.opacity <= 0 { continue }
            budget -= 1
            let copy: CALayer = child is CAShapeLayer ? CAShapeLayer() : CALayer()
            copy.actions = disabledActions
            copy.bounds = child.bounds
            copy.anchorPoint = child.anchorPoint
            copy.position = child.position
            copy.transform = child.transform
            applyVisualProperties(from: child, to: copy)
            mirrorSublayers(from: child, into: copy, depth: depth + 1, budget: &budget)
            mirrored.append(copy)
        }
        target.sublayers = mirrored.isEmpty ? nil : mirrored
    }
}

private enum InvertExemptionPlane {
    case base
    case scrollRaised(LoomMediaScrollContainer)
    case raised(LoomRaisedView)

    var tag: UInt8 {
        switch self {
        case .base: return 0
        case .scrollRaised: return 1
        case .raised: return 2
        }
    }
}

extension LoomView {
    static var invertColorsEnabledOverride: Bool?

    static var isInvertColorsEnabled: Bool {
        invertColorsEnabledOverride ?? UIAccessibility.isInvertColorsEnabled
    }

    var invertExemptionViews: [LoomInvertExemptionView] {
        guard let state = accessibilityHooks else { return [] }
        return Array(state.invertExemptionViews.values)
    }

    var invertClipViews: [LoomInvertExemptionClipView] {
        guard let state = accessibilityHooks else { return [] }
        return Array(state.invertClipViews.values)
    }

    func invertExemptionView(for element: Element) -> LoomInvertExemptionView? {
        accessibilityHooks?.invertExemptionViews[ObjectIdentifier(element)]
    }

    func syncInvertExemptionsIfNeeded() {
        let candidates = runtime.invertExemptionElements
        if candidates.isEmpty {
            guard let state = accessibilityHooks, state.hasActiveInvertExemptions else { return }
            clearInvertExemptions(in: state)
            removeInvertExemptionObservers(in: state)
            return
        }
        let state = ensureAccessibilityHooks()
        var needsScrollObserver = false
        var liveElements: Set<ObjectIdentifier> = []
        var liveClips: Set<LoomInvertClipKey> = []
        var liveNatives: Set<ObjectIdentifier> = []
        let mirrorsContents = Self.isInvertColorsEnabled
        for element in candidates.values {
            guard element.style.ignoresInvertColors, isInvertExemptionVisible(element) else { continue }
            if let native = nativeView(for: element) {
                let nativeID = ObjectIdentifier(native)
                if state.nativeInvertDefaults[nativeID] == nil {
                    state.nativeInvertDefaults[nativeID] = LoomTrackedInvertNative(
                        view: native,
                        original: native.accessibilityIgnoresInvertColors
                    )
                }
                native.accessibilityIgnoresInvertColors = true
                liveNatives.insert(nativeID)
                continue
            }
            let scroll = nearestScrollAncestor(of: element)
            if scroll != nil { needsScrollObserver = true }
            guard element.rendered else { continue }
            let elementFrame = rect(of: element)
            guard !elementFrame.isEmpty else { continue }
            let clipRect = invertClipRect(for: element)
            guard !clipRect.isNull, !clipRect.isEmpty, elementFrame.intersects(clipRect) else { continue }
            let id = ObjectIdentifier(element)
            liveElements.insert(id)
            let view: LoomInvertExemptionView
            if let existing = state.invertExemptionViews[id] {
                view = existing
            } else {
                view = LoomInvertExemptionView(frame: .zero)
                state.invertExemptionViews[id] = view
            }
            view.element = element
            view.accessibilityIgnoresInvertColors = true
            let plane = invertExemptionPlane(for: element, scroll: scroll)
            if let scroll {
                let clipKey = LoomInvertClipKey(scroll: ObjectIdentifier(scroll), plane: plane.tag)
                liveClips.insert(clipKey)
                let clipView: LoomInvertExemptionClipView
                if let existing = state.invertClipViews[clipKey] {
                    clipView = existing
                } else {
                    clipView = LoomInvertExemptionClipView(frame: clipRect)
                    state.invertClipViews[clipKey] = clipView
                }
                if clipView.frame != clipRect { clipView.frame = clipRect }
                placeInvertExemptionView(clipView, in: plane)
                let localFrame = elementFrame.offsetBy(dx: -clipRect.minX, dy: -clipRect.minY)
                if view.frame != localFrame { view.frame = localFrame }
                if view.superview !== clipView { clipView.addSubview(view) }
            } else {
                if view.frame != elementFrame { view.frame = elementFrame }
                placeInvertExemptionView(view, in: plane)
            }
            view.syncLayer(from: element.renderObject as? CALayer, mirrorsContents: mirrorsContents)
        }
        for (id, view) in state.invertExemptionViews where !liveElements.contains(id) {
            view.removeFromSuperview()
            state.invertExemptionViews[id] = nil
        }
        for (key, clipView) in state.invertClipViews where !liveClips.contains(key) {
            clipView.removeFromSuperview()
            state.invertClipViews[key] = nil
        }
        for (nativeID, entry) in state.nativeInvertDefaults where !liveNatives.contains(nativeID) {
            entry.view?.accessibilityIgnoresInvertColors = entry.original
            state.nativeInvertDefaults[nativeID] = nil
        }
        syncInvertExemptionObservers(in: state, needsScrollObserver: needsScrollObserver)
    }

    private func syncInvertExemptionObservers(in state: LoomAccessibilityHostHooksState, needsScrollObserver: Bool) {
        if state.invertObserver == nil {
            state.invertObserver = NotificationCenter.default.addObserver(
                forName: UIAccessibility.invertColorsStatusDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.syncInvertExemptionsIfNeeded()
            }
        }
        if needsScrollObserver {
            if state.invertScrollObserverID == nil {
                state.invertScrollObserverID = addScrollObserver(strips: true) { [weak self] _ in
                    self?.syncInvertExemptionsIfNeeded()
                }
            }
        } else if let scrollObserverID = state.invertScrollObserverID {
            removeScrollObserver(scrollObserverID)
            state.invertScrollObserverID = nil
        }
    }

    private func removeInvertExemptionObservers(in state: LoomAccessibilityHostHooksState) {
        if let observer = state.invertObserver {
            NotificationCenter.default.removeObserver(observer)
            state.invertObserver = nil
        }
        if let scrollObserverID = state.invertScrollObserverID {
            removeScrollObserver(scrollObserverID)
            state.invertScrollObserverID = nil
        }
    }

    private func isInvertExemptionVisible(_ element: Element) -> Bool {
        var current = element
        while true {
            if current.style.hidden { return false }
            guard let parent = current.parent else { return current === runtime.root }
            if !parent.hostsChosenAlternative(current) { return false }
            current = parent
        }
    }

    private func nearestScrollAncestor(of element: Element) -> Element? {
        var ancestor = element.layoutParent
        while let current = ancestor {
            if current.kind.isScroll { return current }
            ancestor = current.layoutParent
        }
        return nil
    }

    private func invertClipRect(for element: Element) -> CGRect {
        var clip = bounds
        var ancestor = element.layoutParent
        while let current = ancestor {
            if current.kind.isScroll {
                clip = clip.intersection(rect(of: current))
            }
            ancestor = current.layoutParent
        }
        return clip
    }

    private func invertExemptionPlane(for element: Element, scroll: Element?) -> InvertExemptionPlane {
        guard let layer = element.renderObject as? CALayer else { return .base }
        if let raisedView, raisedView.superview === self, Renderer.reaches(layer, raisedView.content) {
            return .raised(raisedView)
        }
        if let scroll, let container = mediaContainers[ObjectIdentifier(scroll)], container.superview === self,
           Renderer.reaches(layer, container.layer) {
            return .scrollRaised(container)
        }
        return .base
    }

    private static func isInvertExemptionHost(_ view: UIView) -> Bool {
        view is LoomInvertExemptionView || view is LoomInvertExemptionClipView
    }

    private func placeInvertExemptionView(_ view: UIView, in plane: InvertExemptionPlane) {
        switch plane {
        case .base:
            if let belowView, belowView.superview === self {
                if view.superview !== self {
                    insertSubview(view, aboveSubview: belowView)
                } else if let belowIndex = subviews.firstIndex(of: belowView),
                          let currentIndex = subviews.firstIndex(of: view),
                          currentIndex < belowIndex || subviews[(belowIndex + 1)..<currentIndex].contains(where: { !Self.isInvertExemptionHost($0) }) {
                    insertSubview(view, aboveSubview: belowView)
                }
            } else {
                if view.superview !== self {
                    insertSubview(view, at: 0)
                } else if let currentIndex = subviews.firstIndex(of: view),
                          subviews[..<currentIndex].contains(where: { !Self.isInvertExemptionHost($0) }) {
                    insertSubview(view, at: 0)
                }
            }
        case let .scrollRaised(container):
            if view.superview !== self {
                insertSubview(view, aboveSubview: container)
            } else if let anchorIndex = subviews.firstIndex(of: container),
                      let currentIndex = subviews.firstIndex(of: view),
                      currentIndex < anchorIndex || subviews[(anchorIndex + 1)..<currentIndex].contains(where: { !Self.isInvertExemptionHost($0) }) {
                insertSubview(view, aboveSubview: container)
            }
        case let .raised(raised):
            if view.superview !== self {
                insertSubview(view, aboveSubview: raised)
            } else if let anchorIndex = subviews.firstIndex(of: raised),
                      let currentIndex = subviews.firstIndex(of: view),
                      currentIndex < anchorIndex || subviews[(anchorIndex + 1)..<currentIndex].contains(where: { !Self.isInvertExemptionHost($0) }) {
                insertSubview(view, aboveSubview: raised)
            }
        }
    }

    private func clearInvertExemptions(in state: LoomAccessibilityHostHooksState) {
        for view in state.invertExemptionViews.values {
            view.removeFromSuperview()
        }
        state.invertExemptionViews.removeAll()
        for clipView in state.invertClipViews.values {
            clipView.removeFromSuperview()
        }
        state.invertClipViews.removeAll()
        for entry in state.nativeInvertDefaults.values {
            entry.view?.accessibilityIgnoresInvertColors = entry.original
        }
        state.nativeInvertDefaults.removeAll()
    }
}
#endif
