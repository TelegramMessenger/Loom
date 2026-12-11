#if os(Windows)
import Foundation
import LoomGeometry
import LoomUICore

package enum LoomSubviewPosition {
    case above
    case below
}

public typealias LoomPlatformView = LoomCoreView

package protocol LoomToolTipOwner: AnyObject {
    func view(_ view: LoomCoreView, stringForToolTip tag: LoomCoreView.ToolTipTag, point: CGPoint) -> String
}

package struct LoomToolTip: Equatable {
    var tag: LoomCoreView.ToolTipTag?
    var text: String
}

open class LoomCoreView: LoomResponder {
    public struct AutoresizingMask: OptionSet, Hashable {
        public let rawValue: UInt

        public init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        public static let minXMargin = AutoresizingMask(rawValue: 1 << 0)
        public static let width = AutoresizingMask(rawValue: 1 << 1)
        public static let maxXMargin = AutoresizingMask(rawValue: 1 << 2)
        public static let minYMargin = AutoresizingMask(rawValue: 1 << 3)
        public static let height = AutoresizingMask(rawValue: 1 << 4)
        public static let maxYMargin = AutoresizingMask(rawValue: 1 << 5)
    }

    public typealias ToolTipTag = Int

    public enum LayerContentsRedrawPolicy {
        case never
        case onSetNeedsDisplay
    }

    private var storedFrame: CGRect
    private var boundsOrigin: CGPoint = .zero
    private var storedHidden = false
    private var storedSubviews: [LoomCoreView] = []
    private weak var storedWindow: LoomCoreWindow?
    private lazy var backing: LoomCALayer = adoptBackingLayer(makeBackingLayer())
    private lazy var backingDelegate = BackingDelegate(self)

    public private(set) weak var superview: LoomCoreView?
    open var autoresizingMask: AutoresizingMask = []
    open var autoresizesSubviews = true
    open var wantsLayer = true
    open var toolTip: String? {
        didSet {
            guard toolTip != oldValue else { return }
            if let toolTip, !toolTip.isEmpty { renewToolTip(nil, toolTip) } else { storedWindow?.dropToolTip(of: self, tag: nil) }
        }
    }
    open var layerContentsRedrawPolicy: LayerContentsRedrawPolicy = .onSetNeedsDisplay
    package var attachments: [String: Any] = [:]
    private var toolTipRegions: [ToolTipRegion] = []
    private var lastToolTip: ToolTipTag = 0

    public init(frame frameRect: CGRect) {
        storedFrame = frameRect
        super.init()
    }

    public convenience override init() {
        self.init(frame: .zero)
    }

    public required init?(coder: NSCoder) { nil }

    open func makeBackingLayer() -> LoomCALayer { LoomCALayer() }

    private func adoptBackingLayer(_ layer: LoomCALayer) -> LoomCALayer {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        layer.anchorPoint = .zero
        layer.delegate = backingDelegate
        layer.flipsWhenUnhosted = isFlipped
        layer.contentsScale = storedWindow?.backingScaleFactor ?? 1
        layer.isHidden = storedHidden
        layer.bounds = CGRect(origin: boundsOrigin, size: storedFrame.size)
        layer.position = storedFrame.origin
        for view in storedSubviews { layer.addSublayer(view.backing) }
        LoomTransaction.commit()
        return layer
    }

    public var layer: LoomCALayer? { backing }
    package var backingLayer: LoomCALayer? { backing }

    open var frame: CGRect {
        get { storedFrame }
        set {
            if newValue.origin != storedFrame.origin { setFrameOrigin(newValue.origin) }
            if newValue.size != storedFrame.size { setFrameSize(newValue.size) }
        }
    }

    open var bounds: CGRect {
        get { CGRect(origin: boundsOrigin, size: storedFrame.size) }
        set {
            if newValue.origin != boundsOrigin { setBoundsOrigin(newValue.origin) }
            if newValue.size != storedFrame.size { setFrameSize(newValue.size) }
        }
    }

    open func setFrameOrigin(_ newOrigin: CGPoint) {
        storedFrame.origin = newOrigin
        syncGeometry()
    }

    open func setFrameSize(_ newSize: CGSize) {
        let oldSize = storedFrame.size
        storedFrame.size = newSize
        syncGeometry()
        guard oldSize != newSize else { return }
        if autoresizesSubviews { resizeSubviews(withOldSize: oldSize) }
        needsLayout = true
    }

    open func setBoundsOrigin(_ newOrigin: CGPoint) {
        boundsOrigin = newOrigin
        syncGeometry()
    }

    private func syncGeometry() {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        backing.bounds = CGRect(origin: boundsOrigin, size: storedFrame.size)
        backing.position = storedFrame.origin
        LoomTransaction.commit()
    }

    open func resizeSubviews(withOldSize oldSize: CGSize) {
        for view in storedSubviews { view.resize(withOldSuperviewSize: oldSize) }
    }

    open func resize(withOldSuperviewSize oldSize: CGSize) {
        guard let superview, !autoresizingMask.isEmpty else { return }
        let size = superview.bounds.size
        let x = Self.resized(storedFrame.minX, storedFrame.width, oldSize.width, size.width, autoresizingMask.contains(.minXMargin), autoresizingMask.contains(.width), autoresizingMask.contains(.maxXMargin))
        let y = Self.resized(storedFrame.minY, storedFrame.height, oldSize.height, size.height, autoresizingMask.contains(.minYMargin), autoresizingMask.contains(.height), autoresizingMask.contains(.maxYMargin))
        frame = CGRect(x: x.origin, y: y.origin, width: x.length, height: y.length)
    }

    private struct Span {
        var origin: CGFloat
        var length: CGFloat
    }

    private static func resized(_ origin: CGFloat, _ length: CGFloat, _ old: CGFloat, _ new: CGFloat, _ leading: Bool, _ middle: Bool, _ trailing: Bool) -> Span {
        let parts: [(flexible: Bool, size: CGFloat)] = [(leading, origin), (middle, length), (trailing, old - origin - length)]
        let flexible = parts.filter { $0.flexible }
        guard !flexible.isEmpty else { return Span(origin: origin, length: length) }
        let total = flexible.reduce(0) { $0 + $1.size }
        let grown = parts.map { part -> CGFloat in
            guard part.flexible else { return part.size }
            return part.size + (new - old) * (total == 0 ? 1 / CGFloat(flexible.count) : part.size / total)
        }
        return Span(origin: grown[0], length: max(0, grown[1]))
    }

    open var isFlipped: Bool { true }
    open var tracksPointer: Bool { false }
    open var inLiveResize: Bool { storedWindow?.inLiveResize ?? false }

    open var isHidden: Bool {
        get { storedHidden }
        set {
            guard newValue != storedHidden else { return }
            storedHidden = newValue
            withoutActions { backing.isHidden = newValue }
            guard superview?.isHiddenOrHasHiddenAncestor != true else { return }
            noteVisibility(hidden: newValue)
        }
    }

    private func noteVisibility(hidden: Bool) {
        if hidden { viewDidHide() } else { viewDidUnhide() }
        for view in storedSubviews where !view.storedHidden { view.noteVisibility(hidden: hidden) }
    }

    open func viewDidHide() {}
    open func viewDidUnhide() {}

    open var isHiddenOrHasHiddenAncestor: Bool {
        storedHidden || superview?.isHiddenOrHasHiddenAncestor == true
    }

    open var alphaValue: CGFloat {
        get { CGFloat(backing.opacity) }
        set { withoutActions { backing.opacity = Float(newValue) } }
    }

    open var clipsToBounds: Bool {
        get { backing.masksToBounds }
        set { backing.masksToBounds = newValue }
    }

    private func withoutActions(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    open var window: LoomCoreWindow? { storedWindow }

    open var subviews: [LoomCoreView] {
        get { storedSubviews }
        set {
            for view in storedSubviews where !newValue.contains(where: { $0 === view }) { view.removeFromSuperview() }
            for view in newValue { addSubview(view) }
        }
    }

    open func addSubview(_ view: LoomCoreView) {
        insert(view, at: storedSubviews.count)
    }

    package func addSubview(_ view: LoomCoreView, positioned place: LoomSubviewPosition, relativeTo other: LoomCoreView?) {
        guard let other, other !== view, storedSubviews.contains(where: { $0 === other }) else {
            insert(view, at: place == .above ? storedSubviews.count : 0)
            return
        }
        if view.superview === self { detach(view) }
        guard let index = storedSubviews.firstIndex(where: { $0 === other }) else { return }
        insert(view, at: place == .above ? index + 1 : index)
    }

    package func sortSubviews(by ranks: [ObjectIdentifier: Int]) {
        sortSubviews { ranks[ObjectIdentifier($0)] ?? 0 < ranks[ObjectIdentifier($1)] ?? 0 }
    }

    package func sortSubviews(_ order: (LoomCoreView, LoomCoreView) -> Bool) {
        let sorted = storedSubviews.enumerated().sorted { a, b in
            if order(a.element, b.element) { return true }
            if order(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
        guard !sorted.elementsEqual(storedSubviews, by: { $0 === $1 }) else { return }
        storedSubviews = sorted
        withoutActions {
            for view in sorted { backing.addSublayer(view.backing) }
        }
    }

    private func detach(_ view: LoomCoreView) {
        storedSubviews.removeAll { $0 === view }
        withoutActions { view.backing.removeFromSuperlayer() }
    }

    private func insert(_ view: LoomCoreView, at index: Int) {
        precondition(!isDescendant(of: view), "view is a part of cycle in its view hierarchy")
        var index = index
        let previous = view.superview
        if let previous {
            if previous === self, let current = storedSubviews.firstIndex(where: { $0 === view }) {
                if current < index { index -= 1 }
                detach(view)
            } else {
                previous.willRemoveSubview(view)
                previous.detach(view)
            }
        }
        let target = storedWindow
        let moved = view.storedWindow !== target
        if previous !== self { view.viewWillMove(toSuperview: self) }
        if moved { view.announce(window: target) }
        index = min(index, storedSubviews.count)
        withoutActions {
            if index < storedSubviews.count {
                backing.insertSublayer(view.backing, below: storedSubviews[index].backing)
            } else if let last = storedSubviews.last {
                backing.insertSublayer(view.backing, above: last.backing)
            } else {
                backing.addSublayer(view.backing)
            }
        }
        storedSubviews.insert(view, at: index)
        view.superview = self
        view.nextResponder = self
        if moved { view.move(to: target) }
        guard previous !== self else { return }
        view.viewDidMoveToSuperview()
        didAddSubview(view)
        needsLayout = true
    }

    open func removeFromSuperview() {
        guard let superview else { return }
        let moved = storedWindow != nil
        superview.willRemoveSubview(self)
        viewWillMove(toSuperview: nil)
        if moved { announce(window: nil) }
        superview.detach(self)
        self.superview = nil
        nextResponder = nil
        if moved { move(to: nil) }
        viewDidMoveToSuperview()
        superview.needsLayout = true
    }

    private func announce(window: LoomCoreWindow?) {
        viewWillMove(toWindow: window)
        for view in storedSubviews { view.announce(window: window) }
    }

    private func move(to window: LoomCoreWindow?) {
        let left = storedWindow
        storedWindow = window
        if let left, left !== window {
            if left.firstResponder === self { left.resign(self) }
            left.dropToolTip(of: self)
        }
        if let window { viewScaleChanged(window.backingScaleFactor) }
        viewDidMoveToWindow()
        for view in storedSubviews { view.move(to: window) }
    }

    private func viewScaleChanged(_ scale: CGFloat) {
        guard backing.contentsScale != scale else { return }
        withoutActions { backing.contentsScale = scale }
        viewDidChangeBackingProperties()
    }

    func join(_ window: LoomCoreWindow?) {
        announce(window: window)
        move(to: window)
    }

    func scaleChanged(_ scale: CGFloat) {
        viewScaleChanged(scale)
        for view in storedSubviews { view.scaleChanged(scale) }
    }

    func liveResizeChanged(_ resizing: Bool) {
        if resizing { viewWillStartLiveResize() } else { viewDidEndLiveResize() }
        for view in storedSubviews { view.liveResizeChanged(resizing) }
    }

    open func viewWillMove(toSuperview newSuperview: LoomCoreView?) {}
    open func viewDidMoveToSuperview() {}
    open func viewWillMove(toWindow newWindow: LoomCoreWindow?) {}
    open func viewDidMoveToWindow() {}
    open func didAddSubview(_ subview: LoomCoreView) {}
    open func willRemoveSubview(_ subview: LoomCoreView) {}
    open func viewDidChangeBackingProperties() {}
    open func viewWillStartLiveResize() {}
    open func viewDidEndLiveResize() {}
    open func updateTrackingAreas() {}

    open var needsLayout: Bool {
        get { backing.needsLayout() }
        set { if newValue { backing.setNeedsLayout() } }
    }

    open var needsDisplay: Bool {
        get { backing.needsDisplay() }
        set { if newValue { backing.setNeedsDisplay() } }
    }

    open func layout() {}

    open func layoutSubtreeIfNeeded() {
        backing.layoutIfNeeded()
    }

    private struct ToolTipRegion {
        var tag: ToolTipTag
        var rect: CGRect
        weak var owner: (any LoomToolTipOwner)?
    }

    @discardableResult
    package func addToolTip(_ rect: CGRect, owner: any LoomToolTipOwner, userData: Any?) -> ToolTipTag {
        lastToolTip += 1
        toolTipRegions.append(ToolTipRegion(tag: lastToolTip, rect: rect, owner: owner))
        return lastToolTip
    }

    package func removeToolTip(_ tag: ToolTipTag) {
        toolTipRegions.removeAll { $0.tag == tag }
        storedWindow?.dropToolTip(of: self, tag: tag)
    }

    package func renewToolTip(_ tag: ToolTipTag?, _ text: String) {
        storedWindow?.renewToolTip(of: self, LoomToolTip(tag: tag, text: text))
    }

    package func removeAllToolTips() {
        for region in toolTipRegions { storedWindow?.dropToolTip(of: self, tag: region.tag) }
        toolTipRegions.removeAll()
    }

    package func toolTip(at point: CGPoint) -> LoomToolTip? {
        if let region = toolTipRegions.last(where: { $0.rect.contains(point) }),
           let text = region.owner?.view(self, stringForToolTip: region.tag, point: point), !text.isEmpty {
            return LoomToolTip(tag: region.tag, text: text)
        }
        guard let toolTip, !toolTip.isEmpty else { return nil }
        return LoomToolTip(tag: nil, text: toolTip)
    }

    open var fittingSize: CGSize { storedFrame.size }

    open func draw(_ dirtyRect: CGRect, in context: LoomCGContext) {}

    public func isDescendant(of view: LoomCoreView) -> Bool {
        var current: LoomCoreView? = self
        while let node = current {
            if node === view { return true }
            current = node.superview
        }
        return false
    }

    private var offsetInWindow: CGPoint {
        var offset = CGPoint.zero
        var current: LoomCoreView? = self
        while let view = current {
            offset.x += view.storedFrame.minX - view.boundsOrigin.x
            offset.y += view.storedFrame.minY - view.boundsOrigin.y
            current = view.superview
        }
        return offset
    }

    open func convert(_ point: CGPoint, to view: LoomCoreView?) -> CGPoint {
        let from = offsetInWindow, to = view?.offsetInWindow ?? .zero
        return CGPoint(x: point.x + from.x - to.x, y: point.y + from.y - to.y)
    }

    open func convert(_ point: CGPoint, from view: LoomCoreView?) -> CGPoint {
        let from = view?.offsetInWindow ?? .zero, to = offsetInWindow
        return CGPoint(x: point.x + from.x - to.x, y: point.y + from.y - to.y)
    }

    open func convert(_ rect: CGRect, to view: LoomCoreView?) -> CGRect {
        CGRect(origin: convert(rect.origin, to: view), size: rect.size)
    }

    open func convert(_ rect: CGRect, from view: LoomCoreView?) -> CGRect {
        CGRect(origin: convert(rect.origin, from: view), size: rect.size)
    }

    open var visibleRect: CGRect {
        guard !isHiddenOrHasHiddenAncestor else { return .zero }
        var visible = bounds
        var ancestor = superview
        while let view = ancestor, !visible.isNull {
            if view.backing.masksToBounds || view.superview == nil {
                visible = visible.intersection(convert(view.bounds, from: view))
            }
            ancestor = view.superview
        }
        return visible.isNull ? .zero : visible
    }

    open func mouseDownCanMoveWindow(at point: CGPoint) -> Bool { true }

    open func hitTest(_ point: CGPoint) -> LoomCoreView? {
        guard !storedHidden, alphaValue > 0 else { return nil }
        let local = CGPoint(x: point.x - storedFrame.minX + boundsOrigin.x, y: point.y - storedFrame.minY + boundsOrigin.y)
        if backing.masksToBounds, !bounds.contains(local) { return nil }
        for view in storedSubviews.reversed() {
            if let hit = view.hitTest(local) { return hit }
        }
        return bounds.contains(local) ? self : nil
    }

    private final class BackingDelegate: LoomLayerDelegate {
        weak var view: LoomCoreView?

        init(_ view: LoomCoreView) {
            self.view = view
        }

        func action(for layer: LoomCoreLayer, forKey event: String) -> LoomAction? { NSNull() }

        func draw(_ layer: LoomCoreLayer, in ctx: LoomGraphicsContext) {
            guard let view else { return }
            view.draw(view.bounds, in: ctx)
        }

        func layoutSublayers(of layer: LoomCoreLayer) {
            view?.layout()
        }
    }
}
#endif
