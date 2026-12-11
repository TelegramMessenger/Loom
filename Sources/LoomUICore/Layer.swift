import Foundation
import LoomGeometry

public protocol LoomAction: AnyObject {
    func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?)
}

extension NSNull: LoomAction {
    public func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {}
}

public protocol LoomLayerDelegate: AnyObject {
    func action(for layer: LoomCoreLayer, forKey event: String) -> LoomAction?
    func draw(_ layer: LoomCoreLayer, in ctx: LoomGraphicsContext)
    func layoutSublayers(of layer: LoomCoreLayer)
}

extension LoomLayerDelegate {
    public func action(for layer: LoomCoreLayer, forKey event: String) -> LoomAction? { nil }
    public func draw(_ layer: LoomCoreLayer, in ctx: LoomGraphicsContext) {}
    public func layoutSublayers(of layer: LoomCoreLayer) {}
}

open class LoomCoreLayer {
    private var geometry = LoomLayerGeometry()
    private var storedSublayers: [LoomCoreLayer] = []
    private var storedMask: LoomCoreLayer?
    private var storedOpacity: Float = 1
    private var storedHidden = false
    private var storedMasksToBounds = false
    private var storedDoubleSided = true
    private var storedName: String?
    private var timing = LoomLayerTiming()
    private var look = LoomLayerLook()
    private var modelLayer: LoomCoreLayer?
    private var isPresented = false
    private var needsPresenting = false
    private var layoutDirty = true
    private var layoutBelow = false
    private var displayDirty = false
    private var displayBelow = false
    private static var passRoots: [LoomCoreLayer] = []

    public private(set) weak var superlayer: LoomCoreLayer? {
        didSet {
            oldValue?.setNeedsLayout()
            if let superlayer {
                if superlayer.isHosted { awaitPresenting() }
                superlayer.layoutDirty = true
                superlayer.markLayoutBelow()
                if displayDirty || displayBelow { superlayer.markDisplayBelow() }
            } else if oldValue != nil {
                leftTree()
            }
        }
    }
    open weak var delegate: LoomLayerDelegate?
    open var actions: [String: LoomAction]?
    open var style: [AnyHashable: Any]?

    private var running: [RunningAnimation] = []
    private var enrolled = false
    private var values: [String: Any] = [:]
    package private(set) var backing: LoomLayerBacking?
    package private(set) var changes: LoomLayerChanges = []
    package var flipsWhenUnhosted = false
    package var isHostRoot = false {
        didSet {
            if isHostRoot {
                awaitPresenting()
                if layoutDirty || layoutBelow || displayDirty || displayBelow { schedulePass() }
            }
        }
    }

    public init() {}

    public init(layer: Any) {}

    func adopt(_ source: LoomCoreLayer) {
        geometry = source.geometry
        storedOpacity = source.storedOpacity
        storedHidden = source.storedHidden
        storedMasksToBounds = source.storedMasksToBounds
        storedDoubleSided = source.storedDoubleSided
        storedName = source.storedName
        timing = source.timing
        look = source.look
        style = source.style
        values = source.values
    }

    package var layerGeometry: LoomLayerGeometry { geometry }

    open class func defaultAction(forKey event: String) -> LoomAction? { nil }

    open func action(forKey event: String) -> LoomAction? {
        if let action = delegate?.action(for: self, forKey: event) {
            return action is NSNull ? nil : action
        }
        if let action = actions?[event] {
            return action is NSNull ? nil : action
        }
        if let styled = (style?["actions"] as? [String: LoomAction])?[event] {
            return styled is NSNull ? nil : styled
        }
        if let action = type(of: self).defaultAction(forKey: event) {
            return action is NSNull ? nil : action
        }
        #if canImport(QuartzCore)
        return nil
        #else
        return implicitAction(forKey: event)
        #endif
    }

    func actionForChange(_ event: String, _ change: LoomLayerChanges, _ changed: Bool) -> LoomAction? {
        guard changed else { return nil }
        if !change.isEmpty { record(change) }
        guard !LoomTransaction.disableActions() else { return nil }
        return action(forKey: event)
    }

    private func record(_ change: LoomLayerChanges) {
        changes.formUnion(change)
        if backing != nil { enrol() }
    }

    package func bind(_ backing: LoomLayerBacking?) {
        self.backing = backing
        changes = []
    }

    func run(_ action: LoomAction?, _ event: String) {
        action?.run(forKey: event, object: self, arguments: nil)
    }

    open var bounds: CGRect {
        get { geometry.bounds }
        set {
            let changed = geometry.bounds != newValue
            let action = actionForChange("bounds", .geometry, changed)
            geometry.bounds = newValue
            if changed {
                setNeedsLayout()
                superlayer?.setNeedsLayout()
                if needsDisplayOnBoundsChange { setNeedsDisplay() }
            }
            run(action, "bounds")
        }
    }

    open var position: CGPoint {
        get { geometry.position }
        set {
            let action = actionForChange("position", .geometry, geometry.position != newValue)
            geometry.position = newValue
            run(action, "position")
        }
    }

    open var zPosition: CGFloat {
        get { geometry.zPosition }
        set {
            let action = actionForChange("zPosition", .geometry, geometry.zPosition != newValue)
            geometry.zPosition = newValue
            run(action, "zPosition")
        }
    }

    open var anchorPoint: CGPoint {
        get { geometry.anchorPoint }
        set {
            let action = actionForChange("anchorPoint", .geometry, geometry.anchorPoint != newValue)
            geometry.anchorPoint = newValue
            run(action, "anchorPoint")
        }
    }

    open var anchorPointZ: CGFloat {
        get { geometry.anchorPointZ }
        set {
            let action = actionForChange("anchorPointZ", .geometry, geometry.anchorPointZ != newValue)
            geometry.anchorPointZ = newValue
            run(action, "anchorPointZ")
        }
    }

    open var transform: LoomTransform3D {
        get { geometry.transform }
        set {
            let changed = geometry.transform != newValue
            let action = actionForChange("transform", .geometry, changed)
            geometry.transform = newValue
            if changed { superlayer?.setNeedsLayout() }
            run(action, "transform")
        }
    }

    open var sublayerTransform: LoomTransform3D {
        get { geometry.sublayerTransform }
        set {
            let action = actionForChange("sublayerTransform", .geometry, geometry.sublayerTransform != newValue)
            geometry.sublayerTransform = newValue
            run(action, "sublayerTransform")
        }
    }

    open var isGeometryFlipped: Bool {
        get { geometry.isGeometryFlipped }
        set {
            let action = actionForChange("geometryFlipped", .geometry, geometry.isGeometryFlipped != newValue)
            geometry.isGeometryFlipped = newValue
            run(action, "geometryFlipped")
        }
    }

    open func contentsAreFlipped() -> Bool {
        var flipped = false
        var node: LoomCoreLayer? = self
        while let current = node {
            if current.geometry.isGeometryFlipped { flipped.toggle() }
            if current.flipsWhenUnhosted, current.superlayer == nil { flipped.toggle() }
            node = current.superlayer
        }
        return flipped
    }

    open var frame: CGRect {
        get { geometry.frame }
        set {
            var target = geometry
            target.frame = newValue
            position = target.position
            bounds = target.bounds
        }
    }

    open var opacity: Float {
        get { storedOpacity }
        set {
            let action = actionForChange("opacity", .opacity, storedOpacity != newValue)
            storedOpacity = newValue
            run(action, "opacity")
        }
    }

    open var isHidden: Bool {
        get { storedHidden }
        set {
            let action = actionForChange("hidden", .hidden, storedHidden != newValue)
            storedHidden = newValue
            run(action, "hidden")
        }
    }

    open var masksToBounds: Bool {
        get { storedMasksToBounds }
        set {
            let action = actionForChange("masksToBounds", .masksToBounds, storedMasksToBounds != newValue)
            storedMasksToBounds = newValue
            run(action, "masksToBounds")
        }
    }

    open var isDoubleSided: Bool {
        get { storedDoubleSided }
        set {
            let action = actionForChange("doubleSided", .doubleSided, storedDoubleSided != newValue)
            storedDoubleSided = newValue
            run(action, "doubleSided")
        }
    }

    open var name: String? {
        get { storedName }
        set {
            let action = actionForChange("name", [], storedName != newValue)
            storedName = newValue
            run(action, "name")
        }
    }

    open var backgroundColor: LoomCGColor? {
        get { look.backgroundColor }
        set { setLook("backgroundColor", \.backgroundColor, newValue) }
    }

    open var borderWidth: CGFloat {
        get { look.borderWidth }
        set { setLook("borderWidth", \.borderWidth, newValue) }
    }

    open var borderColor: LoomCGColor? {
        get { look.borderColor }
        set { setLook("borderColor", \.borderColor, newValue) }
    }

    open var cornerRadius: CGFloat {
        get { look.cornerRadius }
        set { setLook("cornerRadius", \.cornerRadius, newValue) }
    }

    open var maskedCorners: LoomCACornerMask {
        get { look.maskedCorners }
        set { setLook("maskedCorners", \.maskedCorners, newValue) }
    }

    open var cornerCurve: LoomCALayerCornerCurve {
        get { look.cornerCurve }
        set { setLook("cornerCurve", \.cornerCurve, newValue) }
    }

    open var shadowColor: LoomCGColor? {
        get { look.shadowColor }
        set { setLook("shadowColor", \.shadowColor, newValue) }
    }

    open var shadowOpacity: Float {
        get { look.shadowOpacity }
        set { setLook("shadowOpacity", \.shadowOpacity, newValue) }
    }

    open var shadowRadius: CGFloat {
        get { look.shadowRadius }
        set { setLook("shadowRadius", \.shadowRadius, newValue) }
    }

    open var shadowOffset: CGSize {
        get { look.shadowOffset }
        set { setLook("shadowOffset", \.shadowOffset, newValue) }
    }

    open var shadowPath: LoomCGPath? {
        get { look.shadowPath }
        set { setLook("shadowPath", \.shadowPath, newValue) }
    }

    open var contentsGravity: LoomCALayerContentsGravity {
        get { look.contentsGravity }
        set { setLook("contentsGravity", \.contentsGravity, newValue) }
    }

    open var contentsScale: CGFloat {
        get { look.contentsScale }
        set { setLook("contentsScale", \.contentsScale, newValue) }
    }

    open var contentsRect: CGRect {
        get { look.contentsRect }
        set { setLook("contentsRect", \.contentsRect, newValue) }
    }

    open var contentsCenter: CGRect {
        get { look.contentsCenter }
        set { setLook("contentsCenter", \.contentsCenter, newValue) }
    }

    open var minificationFilter: LoomCALayerContentsFilter {
        get { look.minificationFilter }
        set { setLook("minificationFilter", \.minificationFilter, newValue) }
    }

    open var magnificationFilter: LoomCALayerContentsFilter {
        get { look.magnificationFilter }
        set { setLook("magnificationFilter", \.magnificationFilter, newValue) }
    }

    open var minificationFilterBias: Float {
        get { look.minificationFilterBias }
        set { setLook("minificationFilterBias", \.minificationFilterBias, newValue) }
    }

    open var allowsGroupOpacity: Bool {
        get { look.allowsGroupOpacity }
        set { setLook("allowsGroupOpacity", \.allowsGroupOpacity, newValue) }
    }

    open var allowsEdgeAntialiasing: Bool {
        get { look.allowsEdgeAntialiasing }
        set { setLook("allowsEdgeAntialiasing", \.allowsEdgeAntialiasing, newValue) }
    }

    open var edgeAntialiasingMask: LoomCAEdgeAntialiasingMask {
        get { look.edgeAntialiasingMask }
        set { setLook("edgeAntialiasingMask", \.edgeAntialiasingMask, newValue) }
    }

    open var isOpaque: Bool {
        get { look.isOpaque }
        set { setLook("opaque", \.isOpaque, newValue) }
    }

    open var shouldRasterize: Bool {
        get { look.shouldRasterize }
        set { setLook("shouldRasterize", \.shouldRasterize, newValue) }
    }

    open var rasterizationScale: CGFloat {
        get { look.rasterizationScale }
        set { setLook("rasterizationScale", \.rasterizationScale, newValue) }
    }

    open var needsDisplayOnBoundsChange = false
    open var filters: [Any]? {
        didSet {
            values[Self.blurPath] = filters?.first as? NSNumber
            record(.filters)
        }
    }

    package static let blurPath = "filters.gaussianBlur.inputRadius"

    package var blurRadius: CGFloat? {
        guard filters?.isEmpty == false, let radius = values[Self.blurPath] as? NSNumber else { return nil }
        return CGFloat(radius.doubleValue)
    }

    open var backgroundFilters: [Any]? {
        get { storedBackgroundFilters }
        set {
            let action = actionForChange("backgroundFilters", .backdrop, backdropFilter != (newValue as? [LoomBackdropFilter])?.first)
            storedBackgroundFilters = newValue
            run(action, "backgroundFilters")
        }
    }

    private var storedBackgroundFilters: [Any]?

    package var backdropFilter: LoomBackdropFilter? { (storedBackgroundFilters as? [LoomBackdropFilter])?.first }

    open var compositingFilter: Any? {
        didSet {
            if let old = oldValue as? String, old == compositingFilter as? String { return }
            record(.filters)
        }
    }

    open var contents: Any? {
        get { look.contents }
        set {
            displayDirty = false
            let action = actionForChange("contents", .contents, (look.contents as AnyObject?) !== (newValue as AnyObject?))
            look.contents = newValue
            run(action, "contents")
        }
    }

    private func setLook<Value: Equatable>(_ event: String, _ property: WritableKeyPath<LoomLayerLook, Value>, _ value: Value) {
        let action = actionForChange(event, .look, look[keyPath: property] != value)
        look[keyPath: property] = value
        run(action, event)
    }

    open var beginTime: Double {
        get { timing.beginTime }
        set { setTiming("beginTime", \.beginTime, newValue) }
    }

    open var duration: Double {
        get { timing.duration }
        set { setTiming("duration", \.duration, newValue) }
    }

    open var speed: Float {
        get { timing.speed }
        set { setTiming("speed", \.speed, newValue) }
    }

    open var timeOffset: Double {
        get { timing.timeOffset }
        set { setTiming("timeOffset", \.timeOffset, newValue) }
    }

    open var repeatCount: Float {
        get { timing.repeatCount }
        set { setTiming("repeatCount", \.repeatCount, newValue) }
    }

    open var repeatDuration: Double {
        get { timing.repeatDuration }
        set { setTiming("repeatDuration", \.repeatDuration, newValue) }
    }

    open var autoreverses: Bool {
        get { timing.autoreverses }
        set { setTiming("autoreverses", \.autoreverses, newValue) }
    }

    open var fillMode: LoomMediaTimingFillMode {
        get { timing.fillMode }
        set { setTiming("fillMode", \.fillMode, newValue) }
    }

    private func setTiming<Value: Equatable>(_ event: String, _ property: WritableKeyPath<LoomLayerTiming, Value>, _ value: Value) {
        let action = actionForChange(event, .timing, timing[keyPath: property] != value)
        timing[keyPath: property] = value
        run(action, event)
    }

    open func convertTime(_ time: Double, from layer: LoomCoreLayer?) -> Double {
        localTime(layer?.mediaTime(time) ?? time)
    }

    open func convertTime(_ time: Double, to layer: LoomCoreLayer?) -> Double {
        let media = mediaTime(time)
        return layer?.localTime(media) ?? media
    }

    private func localTime(_ media: Double) -> Double {
        activeTime(media) ?? 0
    }

    private func activeTime(_ media: Double) -> Double? {
        guard let superlayer else { return timing.local(media) }
        return superlayer.activeTime(media).flatMap(timing.local)
    }

    private func mediaTime(_ local: Double) -> Double {
        let parent = timing.parent(local)
        return superlayer?.mediaTime(parent) ?? parent
    }

    open var mask: LoomCoreLayer? {
        get { storedMask }
        set {
            guard storedMask !== newValue else { return }
            if let newValue {
                precondition(!newValue.isAncestor(of: self), "layer is a part of cycle in its layer tree")
                newValue.detach()
            }
            let action = actionForChange("mask", .mask, true)
            let old = storedMask
            let leaving = old?.orderAction("onOrderOut", in: self)
            let arriving = newValue?.orderAction("onOrderIn", in: self)
            old?.superlayer = nil
            storedMask = newValue
            newValue?.superlayer = self
            run(action, "mask")
            old?.run(leaving, "onOrderOut")
            newValue?.run(arriving, "onOrderIn")
        }
    }

    open var sublayers: [LoomCoreLayer]? {
        get { storedSublayers.isEmpty ? nil : storedSublayers }
        set {
            var incoming: [LoomCoreLayer] = []
            for layer in newValue ?? [] where !incoming.contains(where: { $0 === layer }) {
                precondition(!layer.isAncestor(of: self), "layer is a part of cycle in its layer tree")
                incoming.append(layer)
            }
            let arriving = incoming.filter { $0.superlayer !== self }
            for layer in arriving {
                layer.detach()
            }
            let leaving = storedSublayers.filter { layer in !incoming.contains(where: { $0 === layer }) }
            let action = actionForChange("sublayers", .sublayers, true)
            let leavingActions = leaving.map { $0.orderAction("onOrderOut", in: self) }
            let arrivingActions = arriving.map { $0.orderAction("onOrderIn", in: self) }
            for layer in leaving {
                layer.superlayer = nil
            }
            storedSublayers = incoming
            for layer in incoming {
                layer.superlayer = self
            }
            run(action, "sublayers")
            for (layer, ordered) in zip(leaving, leavingActions) { layer.run(ordered, "onOrderOut") }
            for (layer, ordered) in zip(arriving, arrivingActions) { layer.run(ordered, "onOrderIn") }
        }
    }

    open func addSublayer(_ layer: LoomCoreLayer) {
        insert(layer, at: storedSublayers.count + (layer.superlayer === self ? 1 : 0))
    }

    open func insertSublayer(_ layer: LoomCoreLayer, at index: UInt32) {
        insert(layer, at: Int(index))
    }

    open func insertSublayer(_ layer: LoomCoreLayer, below sibling: LoomCoreLayer?) {
        guard let sibling, sibling !== layer, let index = storedSublayers.firstIndex(where: { $0 === sibling }) else {
            insert(layer, at: 0)
            return
        }
        insert(layer, at: index)
    }

    open func insertSublayer(_ layer: LoomCoreLayer, above sibling: LoomCoreLayer?) {
        guard let sibling, sibling !== layer, let index = storedSublayers.firstIndex(where: { $0 === sibling }) else {
            insert(layer, at: storedSublayers.count + (layer.superlayer === self ? 1 : 0))
            return
        }
        insert(layer, at: index + 1)
    }

    open func replaceSublayer(_ oldLayer: LoomCoreLayer, with newLayer: LoomCoreLayer) {
        guard oldLayer !== newLayer, storedSublayers.contains(where: { $0 === oldLayer }) else { return }
        precondition(!newLayer.isAncestor(of: self), "layer is a part of cycle in its layer tree")
        newLayer.detach()
        guard let index = storedSublayers.firstIndex(where: { $0 === oldLayer }) else { return }
        let action = actionForChange("sublayers", .sublayers, true)
        let leaving = oldLayer.orderAction("onOrderOut", in: self)
        let arriving = newLayer.orderAction("onOrderIn", in: self)
        storedSublayers[index] = newLayer
        oldLayer.superlayer = nil
        newLayer.superlayer = self
        run(action, "sublayers")
        oldLayer.run(leaving, "onOrderOut")
        newLayer.run(arriving, "onOrderIn")
    }

    open func removeFromSuperlayer() {
        detach()
    }

    open func setNeedsLayout() {
        layoutDirty = true
        superlayer?.markLayoutBelow()
        if superlayer == nil, isHostRoot { schedulePass() }
    }

    open func needsLayout() -> Bool { layoutDirty }

    open func layoutIfNeeded() {
        var start = self
        var node = superlayer
        while let current = node {
            if current.layoutDirty { start = current }
            node = current.superlayer
        }
        start.layOut()
    }

    open func layoutSublayers() {
        delegate?.layoutSublayers(of: self)
    }

    open func setNeedsDisplay() {
        displayDirty = true
        superlayer?.markDisplayBelow()
        if superlayer == nil, isHostRoot { schedulePass() }
    }

    open func setNeedsDisplay(_ rect: CGRect) {
        setNeedsDisplay()
    }

    open func needsDisplay() -> Bool { displayDirty }

    open func displayIfNeeded() {
        guard displayDirty else { return }
        displayDirty = false
        display()
    }

    open func display() {
        displayDirty = false
        let scale = contentsScale
        let size = bounds.size
        let width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
        guard width >= 1, height >= 1, width < CGFloat(Int32.max), height < CGFloat(Int32.max) else {
            contents = nil
            return
        }
        let origin = bounds.origin
        let ctm = contentsAreFlipped()
            ? CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: -scale * origin.x, ty: scale * (size.height + origin.y))
            : CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: -scale * origin.x, ty: -scale * origin.y)
        let context = LoomGraphicsContext(width: Int(width), height: Int(height), ctm: ctm)
        draw(in: context)
        contents = context.drawing()
    }

    open func draw(in ctx: LoomGraphicsContext) {
        delegate?.draw(self, in: ctx)
    }

    private func markLayoutBelow() {
        var node: LoomCoreLayer? = self
        var top = self
        while let current = node {
            if current.layoutBelow && current !== self { return }
            current.layoutBelow = true
            top = current
            node = current.superlayer
        }
        if top.isHostRoot { top.schedulePass() }
    }

    private func markDisplayBelow() {
        var node: LoomCoreLayer? = self
        var top = self
        while let current = node {
            if current.displayBelow && current !== self { return }
            current.displayBelow = true
            top = current
            node = current.superlayer
        }
        if top.isHostRoot { top.schedulePass() }
    }

    private func schedulePass() {
        if !LoomCoreLayer.passRoots.contains(where: { $0 === self }) { LoomCoreLayer.passRoots.append(self) }
        LoomTransaction.willCommit = LoomCoreLayer.runPasses
        enrol()
    }

    private static func runPasses() {
        var rounds = 0
        while !passRoots.isEmpty, rounds < 64 {
            rounds += 1
            let roots = passRoots
            passRoots = []
            for root in roots where root.isHostRoot && root.superlayer == nil {
                root.layOut()
                root.redraw()
            }
        }
    }

    func prepareToRender() {
        layOut()
        redraw()
    }

    private func redraw() {
        if displayDirty {
            displayDirty = false
            display()
        }
        guard displayBelow else { return }
        displayBelow = false
        if let storedMask, storedMask.displayDirty || storedMask.displayBelow { storedMask.redraw() }
        for sublayer in storedSublayers where sublayer.displayDirty || sublayer.displayBelow { sublayer.redraw() }
    }

    private func layOut() {
        if layoutDirty {
            layoutDirty = false
            layoutSublayers()
        }
        guard layoutBelow else { return }
        layoutBelow = false
        if let storedMask, storedMask.layoutDirty || storedMask.layoutBelow { storedMask.layOut() }
        for sublayer in storedSublayers where sublayer.layoutDirty || sublayer.layoutBelow { sublayer.layOut() }
    }

    private func insert(_ layer: LoomCoreLayer, at index: Int) {
        precondition(!layer.isAncestor(of: self), "layer is a part of cycle in its layer tree")
        var index = index
        if layer.superlayer === self, let current = storedSublayers.firstIndex(where: { $0 === layer }) {
            let action = actionForChange("sublayers", .sublayers, true)
            storedSublayers.remove(at: current)
            if current < index { index -= 1 }
            storedSublayers.insert(layer, at: min(max(index, 0), storedSublayers.count))
            run(action, "sublayers")
            return
        }
        layer.detach()
        let action = actionForChange("sublayers", .sublayers, true)
        let arriving = layer.orderAction("onOrderIn", in: self)
        storedSublayers.insert(layer, at: min(max(index, 0), storedSublayers.count))
        layer.superlayer = self
        run(action, "sublayers")
        layer.run(arriving, "onOrderIn")
    }

    private func detach() {
        guard let parent = superlayer else { return }
        if parent.storedMask === self {
            parent.mask = nil
            return
        }
        guard let index = parent.storedSublayers.firstIndex(where: { $0 === self }) else { return }
        let action = parent.actionForChange("sublayers", .sublayers, true)
        let leaving = orderAction("onOrderOut", in: parent)
        parent.storedSublayers.remove(at: index)
        superlayer = nil
        parent.run(action, "sublayers")
        run(leaving, "onOrderOut")
    }

    private func orderAction(_ event: String, in parent: LoomCoreLayer) -> LoomAction? {
        parent.isPresented ? actionForChange(event, [], true) : nil
    }

    private func isAncestor(of layer: LoomCoreLayer) -> Bool {
        var current: LoomCoreLayer? = layer
        while let node = current {
            if node === self { return true }
            current = node.superlayer
        }
        return false
    }

    open func add(_ animation: LoomAnimation, forKey key: String?) {
        insertAnimation(animation.copy() as! LoomAnimation, forKey: key)
    }

    fileprivate func insertAnimation(_ animation: LoomAnimation, forKey key: String?) {
        if animation.duration == 0 { animation.duration = LoomTransaction.animationDuration() }
        guard animation.duration > 0 else {
            animation.delegate?.animationDidStart(animation)
            animation.delegate?.animationDidStop(animation, finished: true)
            return
        }
        if let key, let index = running.firstIndex(where: { $0.key == key }) {
            stop(running.remove(at: index))
        }
        running.append(RunningAnimation(key: key, animation: animation, completions: LoomTransaction.animationStarted()))
        changes.insert(.animations)
        enrol()
    }

    package var committedAnimations: [LoomAnimation] {
        running.compactMap { $0.committed ? $0.animation : nil }
    }

    package var layerTiming: LoomLayerTiming { timing }

    open func animation(forKey key: String) -> LoomAnimation? {
        running.first { $0.key == key }?.animation
    }

    open func animationKeys() -> [String]? {
        let keys = running.compactMap(\.key)
        return keys.isEmpty ? nil : keys
    }

    open func removeAnimation(forKey key: String) {
        guard let index = running.firstIndex(where: { $0.key == key }) else { return }
        stop(running.remove(at: index))
        retire()
    }

    open func removeAllAnimations() {
        let removed = running
        running = []
        for entry in removed.reversed() { stop(entry) }
        retire()
    }

    private func stop(_ entry: RunningAnimation) {
        guard !entry.finished else { return }
        entry.finished = true
        record(.animations)
        let started = entry.started
        entry.started = true
        LoomTransaction.schedule {
            if !started { entry.animation.delegate?.animationDidStart(entry.animation) }
            LoomTransaction.animationStopped(entry.completions)
            entry.animation.delegate?.animationDidStop(entry.animation, finished: false)
        }
    }

    private func enrol() {
        guard !enrolled else { return }
        enrolled = true
        LoomTransaction.participate(self)
    }

    private func deliverChanges() {
        guard let backing, !changes.isEmpty else { return }
        let delivered = changes
        changes = []
        backing.layerDidCommit(self, changes: delivered)
    }

    private func leftTree() {
        if !running.isEmpty { enrol() }
        if let mask = storedMask { mask.leftTree() }
        for sublayer in storedSublayers { sublayer.leftTree() }
    }

    private func awaitPresenting() {
        needsPresenting = true
        enrol()
    }

    private func present() {
        isPresented = true
        storedMask?.present()
        for sublayer in storedSublayers { sublayer.present() }
    }

    private var isHosted: Bool {
        var node: LoomCoreLayer? = self
        while let current = node {
            if current.isHostRoot { return true }
            node = current.superlayer
        }
        return false
    }

    private func retire() {
        if running.isEmpty, let index = LoomCoreLayer.animating.firstIndex(where: { $0 === self }) {
            LoomCoreLayer.animating.remove(at: index)
        }
    }

    private static var animating: [LoomCoreLayer] = []

    package static func advanceAnimations(to time: Double) {
        var events: [AnimationEvent] = []
        for layer in animating { layer.advance(to: time, into: &events) }
        animating.removeAll { $0.running.allSatisfy(\.finished) }
        for event in events { event.deliver() }
    }

    package static func nextAnimationEvent(after media: Double) -> Double? {
        var next: Double?
        for layer in animating {
            guard let time = layer.nextAnimationEvent(after: media) else { continue }
            next = min(next ?? time, time)
        }
        return next
    }

    private func nextAnimationEvent(after media: Double) -> Double? {
        var next: Double?
        for entry in running where entry.committed && !entry.finished {
            let local = entry.started ? RunningAnimation.end(of: entry.animation) : entry.animation.beginTime
            guard local.isFinite, let time = mediaTime(ofEvent: local, after: media) else { continue }
            next = min(next ?? time, time)
        }
        return next
    }

    private func mediaTime(ofEvent local: Double, after media: Double) -> Double? {
        var node: LoomCoreLayer? = self
        while let layer = node {
            if layer.timing.speed == 0 { return nil }
            if layer.timing.speed < 0 || layer.timing.isBounded { return media }
            node = layer.superlayer
        }
        return max(mediaTime(local), media)
    }

    private func advance(to media: Double, into events: inout [AnimationEvent]) {
        let time = localTime(media)
        running.removeAll { entry in
            guard entry.committed, !entry.finished else { return false }
            let animation = entry.animation
            if !entry.started, time >= animation.beginTime {
                entry.started = true
                events.append(AnimationEvent(entry: entry, stopped: false))
            }
            guard time >= RunningAnimation.end(of: animation) else { return false }
            entry.finished = true
            events.append(AnimationEvent(entry: entry, stopped: true))
            return animation.isRemovedOnCompletion
        }
    }

    #if !canImport(QuartzCore)
    open func presentationCopy() -> LoomCoreLayer { LoomCoreLayer(layer: self) }

    open func presentation() -> LoomCoreLayer? {
        if modelLayer != nil { return self }
        guard isPresented else { return nil }
        let copy = presentationCopy()
        copy.adopt(self)
        copy.modelLayer = self
        guard let keys = animationKeys() else { return copy }
        copy.storedOpacity = shownOpacity(keys)
        var shownGeometry = geometry
        shownGeometry.bounds = shownBounds(keys)
        shownGeometry.position = shownPosition(keys)
        shownGeometry.zPosition = shownZPosition(keys)
        shownGeometry.anchorPoint = shownAnchorPoint(keys)
        shownGeometry.anchorPointZ = shownAnchorPointZ(keys)
        shownGeometry.transform = shownTransform(keys)
        shownGeometry.sublayerTransform = shownSublayerTransform(keys)
        copy.geometry = shownGeometry
        copy.look.backgroundColor = shownColor(keys, "backgroundColor", look.backgroundColor)
        copy.look.borderColor = shownColor(keys, "borderColor", look.borderColor)
        copy.look.shadowColor = shownColor(keys, "shadowColor", look.shadowColor)
        copy.look.borderWidth = shownNumber(keys, "borderWidth", look.borderWidth)
        copy.look.cornerRadius = shownNumber(keys, "cornerRadius", look.cornerRadius)
        copy.look.shadowOpacity = Float(shownNumber(keys, "shadowOpacity", CGFloat(look.shadowOpacity)))
        copy.look.shadowRadius = shownNumber(keys, "shadowRadius", look.shadowRadius)
        copy.look.shadowOffset = shown(keys, "shadowOffset", look.shadowOffset, LoomPresented.size, LoomPresented.sizeComponent)
        copy.look.contentsScale = shownNumber(keys, "contentsScale", look.contentsScale)
        copy.look.contentsRect = shown(keys, "contentsRect", look.contentsRect, LoomPresented.rect, LoomPresented.rectComponent)
        copy.look.contentsCenter = shown(keys, "contentsCenter", look.contentsCenter, LoomPresented.rect, LoomPresented.rectComponent)
        present(into: copy, keys)
        return copy
    }

    func present(into copy: LoomCoreLayer, _ keys: [String]) {}

    open func model() -> Self {
        modelLayer as? Self ?? self
    }

    private func implicitAction(forKey event: String) -> LoomAction? {
        guard isPresented else { return nil }
        let animation: LoomAnimation
        switch event {
        case "hidden", "masksToBounds", "mask", "sublayers", "maskedCorners", "geometryFlipped":
            animation = LoomTransition()
        case "contents":
            animation = LoomBasicAnimation(keyPath: event)
        default:
            guard let from = presentedValue(forKey: event) else { return nil }
            let basic = LoomBasicAnimation(keyPath: event)
            basic.fromValue = from
            animation = basic
        }
        animation.fillMode = .backwards
        animation.timingFunction = LoomTransaction.animationTimingFunction() ?? LoomMediaTimingFunction(name: .default)
        return animation
    }

    func presentedValue(forKey event: String) -> Any? { value(of: event, animatedBy: animationKeys()) }

    open func value(forKey key: String) -> Any? { value(of: key, animatedBy: nil) ?? values[key] }

    open func value(forKeyPath keyPath: String) -> Any? { value(forKey: keyPath) }

    open func setValue(_ value: Any?, forKey key: String) { setValue(value, forKeyPath: key) }

    open func setValue(_ value: Any?, forKeyPath keyPath: String) {
        if let dot = keyPath.firstIndex(of: "."), let number = LoomPresented.number(value) {
            let step = LoomPresented.ComponentStep(additive: false, value: number)
            let name = String(keyPath[keyPath.index(after: dot)...])
            switch keyPath[..<dot] {
            case "transform":
                var transform = transform
                if LoomPresented.matrixComponent(&transform, name, step) != nil { self.transform = transform }
                return
            case "sublayerTransform":
                var transform = sublayerTransform
                if LoomPresented.matrixComponent(&transform, name, step) != nil { sublayerTransform = transform }
                return
            case "position":
                var position = position
                if LoomPresented.pointComponent(&position, name, step) != nil { self.position = position }
                return
            case "bounds":
                var bounds = bounds
                if LoomPresented.rectComponent(&bounds, name, step) != nil { self.bounds = bounds }
                return
            default: break
            }
        }
        switch keyPath {
        case "opacity": if let number = LoomPresented.number(value) { opacity = Float(number) }
        case "zPosition": if let number = LoomPresented.number(value) { zPosition = CGFloat(number) }
        case "cornerRadius": if let number = LoomPresented.number(value) { cornerRadius = CGFloat(number) }
        case "borderWidth": if let number = LoomPresented.number(value) { borderWidth = CGFloat(number) }
        case "position": if let point = LoomPresented.point(value) { position = point }
        case "bounds": if let rect = LoomPresented.rect(value) { bounds = rect }
        case "transform": if let matrix = LoomPresented.matrix(value) { transform = matrix }
        case "sublayerTransform": if let matrix = LoomPresented.matrix(value) { sublayerTransform = matrix }
        case "backgroundColor": backgroundColor = value as? LoomCGColor
        case "borderColor": borderColor = value as? LoomCGColor
        default:
            values[keyPath] = value
            if keyPath == Self.blurPath { record(.filters) }
        }
    }

    func value(of event: String, animatedBy keys: [String]?) -> Any? {
        switch event {
        case "opacity": return NSNumber(value: shownOpacity(keys))
        case "bounds": return shownBounds(keys)
        case "position": return shownPosition(keys)
        case "zPosition": return NSNumber(value: Double(shownZPosition(keys)))
        case "anchorPoint": return shownAnchorPoint(keys)
        case "anchorPointZ": return NSNumber(value: Double(shownAnchorPointZ(keys)))
        case "transform": return shownTransform(keys)
        case "sublayerTransform": return shownSublayerTransform(keys)
        case "backgroundColor": return shownColor(keys, event, look.backgroundColor)
        case "borderColor": return shownColor(keys, event, look.borderColor)
        case "shadowColor": return shownColor(keys, event, look.shadowColor)
        case "borderWidth": return NSNumber(value: Double(shownNumber(keys, event, look.borderWidth)))
        case "cornerRadius": return NSNumber(value: Double(shownNumber(keys, event, look.cornerRadius)))
        case "shadowOpacity": return NSNumber(value: Float(shownNumber(keys, event, CGFloat(look.shadowOpacity))))
        case "shadowRadius": return NSNumber(value: Double(shownNumber(keys, event, look.shadowRadius)))
        case "shadowOffset": return shown(keys, event, look.shadowOffset, LoomPresented.size, LoomPresented.sizeComponent)
        case "contentsScale": return NSNumber(value: Double(shownNumber(keys, event, look.contentsScale)))
        case "contentsRect": return shown(keys, event, look.contentsRect, LoomPresented.rect, LoomPresented.rectComponent)
        case "contentsCenter": return shown(keys, event, look.contentsCenter, LoomPresented.rect, LoomPresented.rectComponent)
        default: break
        }
        if event.hasPrefix("transform.") {
            return component(of: shownTransform(keys), event.dropFirst("transform.".count))
        }
        if event.hasPrefix("sublayerTransform.") {
            return component(of: shownSublayerTransform(keys), event.dropFirst("sublayerTransform.".count))
        }
        return nil
    }

    private func component(of transform: LoomTransform3D, _ name: Substring) -> Any? {
        LoomTransformComponents(transform)?[component: String(name)].map { NSNumber(value: $0) }
    }

    private func shownOpacity(_ keys: [String]?) -> Float {
        Float(shown(keys, "opacity", Double(storedOpacity), LoomPresented.number, LoomPresented.noComponent))
    }

    private func shownBounds(_ keys: [String]?) -> CGRect {
        shown(keys, "bounds", geometry.bounds, LoomPresented.rect, LoomPresented.rectComponent)
    }

    private func shownPosition(_ keys: [String]?) -> CGPoint {
        shown(keys, "position", geometry.position, LoomPresented.point, LoomPresented.pointComponent)
    }

    private func shownZPosition(_ keys: [String]?) -> CGFloat {
        CGFloat(shown(keys, "zPosition", Double(geometry.zPosition), LoomPresented.number, LoomPresented.noComponent))
    }

    private func shownAnchorPoint(_ keys: [String]?) -> CGPoint {
        shown(keys, "anchorPoint", geometry.anchorPoint, LoomPresented.point, LoomPresented.pointComponent)
    }

    private func shownAnchorPointZ(_ keys: [String]?) -> CGFloat {
        CGFloat(shown(keys, "anchorPointZ", Double(geometry.anchorPointZ), LoomPresented.number, LoomPresented.noComponent))
    }

    private func shownTransform(_ keys: [String]?) -> LoomTransform3D {
        shown(keys, "transform", geometry.transform, LoomPresented.matrix, LoomPresented.matrixComponent)
    }

    private func shownSublayerTransform(_ keys: [String]?) -> LoomTransform3D {
        shown(keys, "sublayerTransform", geometry.sublayerTransform, LoomPresented.matrix, LoomPresented.matrixComponent)
    }

    func shownNumber(_ keys: [String]?, _ keyPath: String, _ model: CGFloat) -> CGFloat {
        CGFloat(shown(keys, keyPath, Double(model), LoomPresented.number, LoomPresented.noComponent))
    }

    func shownColor(_ keys: [String]?, _ keyPath: String, _ model: LoomCGColor?) -> LoomCGColor? {
        guard let keys, let model, let value = LoomPresented.color(model),
              let shown = LoomPresented.evaluate(self, keys, LoomTransaction.now(), value, keyPath, decode: LoomPresented.color, component: LoomPresented.noComponent),
              shown != value else { return model }
        return LoomPresented.platformColor(shown) ?? model
    }

    func shown<V: LoomAnimatable>(_ keys: [String]?, _ keyPath: String, _ model: V, _ decode: (Any?) -> V?, _ component: (inout V, String, LoomPresented.ComponentStep) -> Bool?) -> V {
        guard let keys else { return model }
        return LoomPresented.evaluate(self, keys, LoomTransaction.now(), model, keyPath, decode: decode, component: component) ?? model
    }
    #endif

    open func contains(_ point: CGPoint) -> Bool {
        geometry.contains(point)
    }

    open func hitTest(_ point: CGPoint) -> LoomCoreLayer? {
        guard !storedHidden, storedOpacity > 0 else { return nil }
        guard let hit = geometry.hit(point, under: superlayer?.geometry, isDoubleSided: storedDoubleSided) else { return nil }
        let local = hit.point
        if storedMasksToBounds && !contains(local) { return nil }
        if let mask = storedMask, mask.hitTest(local) == nil { return nil }
        var nearest: LoomCoreLayer?
        var nearestLayer: LoomCoreLayer?
        var nearestDepth: CGFloat?
        for sublayer in storedSublayers {
            guard let found = sublayer.hitTest(local) else { continue }
            guard let previous = nearestLayer else {
                nearest = found
                nearestLayer = sublayer
                continue
            }
            let depth = nearestDepth ?? previous.depth(at: local)
            let candidate = sublayer.depth(at: local)
            if LoomLayerGeometry.takesHit(at: candidate, over: depth) {
                nearest = found
                nearestLayer = sublayer
                nearestDepth = candidate
            } else {
                nearestDepth = depth
            }
        }
        if let nearest { return nearest }
        return contains(local) ? self : nil
    }

    private func depth(at point: CGPoint) -> CGFloat {
        geometry.hit(point, under: superlayer?.geometry, isDoubleSided: true)?.depth ?? -CGFloat.infinity
    }

    open func convert(_ point: CGPoint, from layer: LoomCoreLayer?) -> CGPoint {
        LoomCoreLayer.convert(point, from: layer, to: self)
    }

    open func convert(_ point: CGPoint, to layer: LoomCoreLayer?) -> CGPoint {
        LoomCoreLayer.convert(point, from: self, to: layer)
    }

    open func convert(_ rect: CGRect, from layer: LoomCoreLayer?) -> CGRect {
        LoomCoreLayer.convert(rect, from: layer, to: self)
    }

    open func convert(_ rect: CGRect, to layer: LoomCoreLayer?) -> CGRect {
        LoomCoreLayer.convert(rect, from: self, to: layer)
    }

    open func affineTransform() -> CGAffineTransform {
        CGAffineTransform(a: transform.m11, b: transform.m12, c: transform.m21, d: transform.m22, tx: transform.m41, ty: transform.m42)
    }

    open func setAffineTransform(_ m: CGAffineTransform) {
        var flat = LoomTransform3D.identity
        flat.m11 = m.a
        flat.m12 = m.b
        flat.m21 = m.c
        flat.m22 = m.d
        flat.m41 = m.tx
        flat.m42 = m.ty
        transform = flat
    }

    private static func convert(_ rect: CGRect, from source: LoomCoreLayer?, to target: LoomCoreLayer?) -> CGRect {
        if source === target || rect.isNull { return rect }
        var low = CGPoint(x: CGFloat.infinity, y: CGFloat.infinity), high = CGPoint(x: -CGFloat.infinity, y: -CGFloat.infinity)
        for corner in 0..<4 {
            let p = convert(CGPoint(x: corner & 1 == 0 ? rect.minX : rect.maxX, y: corner & 2 == 0 ? rect.minY : rect.maxY), from: source, to: target)
            low = CGPoint(x: min(low.x, p.x), y: min(low.y, p.y))
            high = CGPoint(x: max(high.x, p.x), y: max(high.y, p.y))
        }
        return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
    }

    private static func convert(_ point: CGPoint, from source: LoomCoreLayer?, to target: LoomCoreLayer?) -> CGPoint {
        if source === target { return point }
        var p = point
        var common: LoomCoreLayer?
        var node = source
        while let current = node {
            if let target, current.isAncestor(of: target) {
                common = current
                break
            }
            p = LoomLayerGeometry.convert(p, by: current.geometry.matrix(under: current.superlayer?.geometry))
            node = current.superlayer
        }
        return descend(p, from: common, to: target)
    }

    private static func descend(_ point: CGPoint, from ancestor: LoomCoreLayer?, to target: LoomCoreLayer?) -> CGPoint {
        guard let target, target !== ancestor else { return point }
        let p = descend(point, from: ancestor, to: target.superlayer)
        return LoomLayerGeometry.convert(p, inverseOf: target.geometry.matrix(under: target.superlayer?.geometry))
    }
}

extension LoomCoreLayer: LoomTransactionParticipant {
    package func transactionDidCommit(at time: Double) {
        defer {
            deliverChanges()
            enrolled = false
        }
        if needsPresenting {
            needsPresenting = false
            if isHosted { present() }
        }
        guard !running.isEmpty else { return }
        guard isHosted else {
            removeAllAnimations()
            return
        }
        let local = localTime(time)
        for entry in running where !entry.committed {
            entry.committed = true
            changes.insert(.animations)
            if entry.animation.beginTime == 0 { entry.animation.beginTime = local }
        }
        if !LoomCoreLayer.animating.contains(where: { $0 === self }) {
            LoomCoreLayer.animating.append(self)
        }
    }
}

private final class RunningAnimation {
    let key: String?
    let animation: LoomAnimation
    let completions: [LoomTransactionCompletion]
    var committed = false
    var started = false
    var finished = false

    init(key: String?, animation: LoomAnimation, completions: [LoomTransactionCompletion]) {
        self.key = key
        self.animation = animation
        self.completions = completions
    }

    static func end(of animation: LoomAnimation) -> Double {
        var timing = LoomMediaTiming(begin: animation.beginTime, duration: animation.duration)
        timing.speed = Double(animation.speed)
        timing.repeatCount = Double(animation.repeatCount)
        timing.repeatDuration = animation.repeatDuration
        timing.autoreverses = animation.autoreverses
        return timing.end
    }
}

private struct AnimationEvent {
    let entry: RunningAnimation
    let stopped: Bool

    func deliver() {
        let animation = entry.animation
        if stopped {
            LoomTransaction.animationStopped(entry.completions)
            animation.delegate?.animationDidStop(animation, finished: true)
        } else {
            animation.delegate?.animationDidStart(animation)
        }
    }
}

extension LoomAnimation: LoomAction {
    public func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {
        guard let layer = object as? LoomCoreLayer else { return }
        let added = copy() as! LoomAnimation
        if let property = added as? LoomPropertyAnimation, property.keyPath == nil {
            property.keyPath = event
        }
        layer.insertAnimation(added, forKey: added is LoomTransition ? "transition" : event)
    }
}

extension LoomCoreLayer: Hashable {
    public static func == (lhs: LoomCoreLayer, rhs: LoomCoreLayer) -> Bool {
        lhs === rhs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}
