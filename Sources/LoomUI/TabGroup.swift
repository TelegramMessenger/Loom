import AppKit
import LoomCore

public enum LoomTabGroup {
    public static var lensEnabled: () -> Bool = { !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    public static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public static var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    public static var eventTime: () -> TimeInterval = { NSApp.currentEvent?.timestamp ?? now() }
    static let settleDuration: TimeInterval = 0.22
    static let selectionDuration: TimeInterval = 0.4
    static let restingBlurRadius: CGFloat = 16
    private static var installed = false

    public static func install() {
        guard !installed else { return }
        installed = true
        LoomPlugins.register { view, document in
            LoomTabGroupPlugin.applies(to: document) ? LoomTabGroupPlugin(view: view, document: document) : nil
        }
    }
}

final class LoomTabGroupPlugin: LoomViewPlugin {
    static func applies(to document: Document) -> Bool {
        !(document.meta["tabGroup"]?.asString ?? "").isEmpty
    }

    weak var view: LoomView?
    let groupId: String
    let stateName: String
    private weak var elasticElement: Element?
    private weak var elasticLayer: LoomLayer?
    private(set) weak var group: Element?
    private weak var itemsContainer: Element?
    private(set) var items: [Element] = []
    private var state: LoomTabGroupState
    private var offsets: [ObjectIdentifier: CGFloat] = [:]
    private var scales: [ObjectIdentifier: CGFloat] = [:]
    private var restingCenters: [ObjectIdentifier: CGFloat] = [:]
    private var restingScale: CGFloat = 0
    let host = LoomLensLayers.plain()
    let pill = LoomLensLayers.plain()
    let liftedPlate = LoomLensLayers.plain()
    private(set) var lens: LoomLensLayers?
    private var requestedLensMode: Bool?
    private var pickupLens: LoomLensLayers?
    private var pickupPlate: CALayer?
    private weak var pickupItem: Element?
    private var pickupCleanup: DispatchWorkItem?
    private var escapeMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var displayObserver: NSObjectProtocol?
    private var cursorPushed = false
    private var tint: CGColor?
    private var isDark = false

    init(view: LoomView, document: Document) {
        self.view = view
        groupId = document.meta["tabGroup"]?.asString ?? ""
        stateName = document.meta["tabGroupState"]?.asString ?? "tabGroup"
        state = LoomTabGroupState(elastic: document.meta["tabGroupElasticSelection"] == .bool(true))
        pill.masksToBounds = true
        pill.loomContinuousCorners = true
        liftedPlate.opacity = 0
        liftedPlate.loomContinuousCorners = true
        liftedPlate.borderWidth = 0.5
        liftedPlate.shadowOpacity = 0.2
        liftedPlate.shadowRadius = 10
        liftedPlate.shadowOffset = CGSize(width: 0, height: 2)
        liftedPlate.shadowColor = CGColor(gray: 0, alpha: 1)
        host.addSublayer(pill)
        host.addSublayer(liftedPlate)
        displayObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cancelSelection(animated: false)
            self?.updateSelection(animated: false)
        }
    }

    deinit {
        pickupCleanup?.cancel()
        if cursorPushed { NSCursor.pop() }
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if let displayObserver { NSWorkspace.shared.notificationCenter.removeObserver(displayObserver) }
    }

    var needs: LoomPluginNeeds { [.transforms] }

    var count: Int { state.count }
    var selectedIndex: Int { state.selectedIndex }
    var gesture: LoomTabGroupGesture? { state.gesture }
    private var size: CGSize { state.contents.size }
    private var settings: LoomTabGroupState.Settings { LoomTabGroupState.Settings(view?.runtime.value(of: stateName) ?? .null) }

    private var scale: CGFloat { view?.window?.loomRasterScale ?? 2 }

    private var layout: LoomTabGroupLayout { LoomTabGroupLayout(size: size, count: items.count, scale: scale, rightToLeft: view?.layoutEngine.rightToLeft == true) }

    private var reduceMotion: Bool { LoomTabGroup.reduceMotion() }

    private var reorderTransition: LoomSegmentsTransition {
        reduceMotion ? .immediate : .easeOut(LoomTabGroup.settleDuration)
    }

    var selectionFrame: CGRect { lens?.currentFrame ?? pill.frame }

    var isLifted: Bool { state.selectionGesture != nil && !reduceMotion }

    func transform(for element: Element) -> CATransform3D? {
        let id = ObjectIdentifier(element)
        let dx = offsets[id] ?? 0
        let s = scales[id] ?? 1
        guard dx != 0 || s != 1 else { return nil }
        var t = CATransform3DMakeTranslation(dx, 0, 0)
        if s != 1 { t = CATransform3DScale(t, s, s, 1) }
        return t
    }

    func didRender(_ view: LoomView) {
        sync(view)
    }

    func detach(_ view: LoomView) {
        finishGesture()
        clearPickup()
        lens?.reset()
        lens?.root.removeFromSuperlayer()
        lens = nil
        requestedLensMode = nil
        host.removeFromSuperlayer()
        offsets.removeAll()
        scales.removeAll()
    }

    func sync(_ view: LoomView) {
        guard let root = view.runtime.root as Element? else { return }
        guard let found = LoomTabGroupElements(groupId, in: root) else {
            if group != nil || !items.isEmpty || elasticLayer != nil {
                cancelSelection(animated: false)
                items = []
                state.removeItems()
                group = nil
                host.removeFromSuperlayer()
                lens?.reset()
            }
            return
        }
        if found.group.style.disabled || view.isBusy(found.group) { cancelSelection(animated: false) }
        itemsContainer = found.container
        let settings = self.settings
        let contents = LoomTabGroupState.Contents(size: view.absoluteFrame(found.group).size, keys: found.items.map(ObjectIdentifier.init), ids: found.items.map(\.style.id))
        let change = state.change(to: settings, contents, groupChanged: group !== found.group)
        if change.cancels { cancelSelection(animated: false) }
        group = found.group
        items = found.items
        state.apply(settings, contents)
        if change.rebuilds {
            offsets = offsets.filter { contents.keys.contains($0.key) }
            scales = scales.filter { contents.keys.contains($0.key) }
            restingCenters = restingCenters.filter { contents.keys.contains($0.key) }
        }
        attachHost(view, container: found.container)
        updateTheme(view)
        if settings.hidden { return }
        if updateLensMode() || change.rebuilds {
            updateItemFrames(transition: .immediate)
            updateSelection(animated: false)
            return
        }
        if gesture == nil, pickupItem == nil, restingLayoutMoved() {
            updateItemFrames(transition: .immediate)
        }
        if change.selects && gesture == nil {
            updateSelection(animated: true)
        } else {
            let reordering = state.reorderGesture != nil || pickupItem != nil
            updateLens(transition: reordering ? reorderTransition : .immediate)
        }
    }

    private func attachHost(_ view: LoomView, container: Element) {
        guard let containerLayer = container.renderObject as? CALayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if container === group {
            if host.superlayer !== containerLayer || containerLayer.sublayers?.first !== host {
                containerLayer.insertSublayer(host, at: 0)
            }
            host.frame = containerLayer.bounds
        } else if let parent = containerLayer.superlayer {
            if host.superlayer !== parent || parent.sublayers.flatMap({ $0.firstIndex(of: host) }).map({ $0 + 1 }) != parent.sublayers?.firstIndex(of: containerLayer) {
                parent.insertSublayer(host, below: containerLayer)
            }
            host.frame = containerLayer.frame
            host.bounds = CGRect(origin: .zero, size: containerLayer.bounds.size)
        }
        lens?.layoutHost(host.bounds)
        CATransaction.commit()
    }

    private func updateTheme(_ view: LoomView) {
        let theme = view.theme
        let text = theme.color(.token("text"), default: "text")
        isDark = theme.isDark
        let next = text.copy(alpha: isDark ? 0.12 : 0.08) ?? text
        guard tint != next else { return }
        tint = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.backgroundColor = next
        liftedPlate.backgroundColor = theme.color(.token("card"), default: "card").copy(alpha: 0.85)
        liftedPlate.borderColor = text.copy(alpha: 0.1)
        pickupPlate?.backgroundColor = liftedPlate.backgroundColor
        pickupPlate?.borderColor = liftedPlate.borderColor
        CATransaction.commit()
    }

    private func layer(_ e: Element) -> CALayer? { e.renderObject as? CALayer }

    private func restFrame(_ e: Element) -> CGRect {
        guard let view, let group else { return e.frame }
        let g = view.absoluteFrame(group)
        let f = view.absoluteFrame(e)
        let base = hostOrigin()
        return f.offsetBy(dx: -g.minX - base.x, dy: -g.minY - base.y)
    }

    private func hostOrigin() -> CGPoint {
        guard let view, let group, let container = itemsContainer, container !== group else { return .zero }
        let g = view.absoluteFrame(group)
        let c = view.absoluteFrame(container)
        return CGPoint(x: c.minX - g.minX, y: c.minY - g.minY)
    }

    private func displayedOffset(_ e: Element) -> CGFloat {
        let id = ObjectIdentifier(e)
        guard let l = layer(e), l.animation(forKey: "loom.tabGroup.transform") != nil, let shown = l.presentation()?.transform else { return offsets[id] ?? 0 }
        return shown.m41 - e.style.offsetX * shown.m11
    }

    private func displayedCenter(_ index: Int) -> CGFloat {
        let e = items[index]
        return restFrame(e).midX + hostOrigin().x + displayedOffset(e)
    }

    private func set(_ e: Element, offset: CGFloat?, scale: CGFloat?, transition: LoomSegmentsTransition, fromCenter: CGFloat? = nil) {
        guard let view else { return }
        let id = ObjectIdentifier(e)
        let nextOffset = offset ?? offsets[id] ?? 0
        let nextScale = scale ?? scales[id] ?? 1
        guard fromCenter != nil || nextOffset != (offsets[id] ?? 0) || nextScale != (scales[id] ?? 1) else { return }
        let l = layer(e)
        let previous = l.flatMap { layer -> CATransform3D? in
            guard fromCenter == nil else { return nil }
            if layer.animation(forKey: "loom.tabGroup.transform") != nil, let shown = layer.presentation() {
                return shown.transform
            }
            return layer.transform
        }
        offsets[id] = nextOffset == 0 ? nil : nextOffset
        scales[id] = nextScale == 1 ? nil : nextScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.refreshTransform(e)
        CATransaction.commit()
        guard let l else { return }
        var from = previous ?? l.transform
        if let fromCenter {
            from.m41 += fromCenter - l.convert(l.bounds, to: host).midX
        }
        l.removeAnimation(forKey: "loom.tabGroup.transform")
        guard !CATransform3DEqualToTransform(from, l.transform) else { return }
        switch transition {
        case .immediate:
            break
        case let .spring(d):
            l.add(SegmentsLayer.spring("transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: l.transform), duration: d), forKey: "loom.tabGroup.transform")
        case let .easeOut(d):
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = NSValue(caTransform3D: from)
            a.toValue = NSValue(caTransform3D: l.transform)
            a.duration = d
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            a.isRemovedOnCompletion = true
            l.add(a, forKey: "loom.tabGroup.transform")
        }
    }

    private func updateItemFrames(transition: LoomSegmentsTransition, from centers: [String: CGFloat] = [:]) {
        let layout = self.layout
        guard layout.itemFrames.count == items.count else { return }
        let dragged = state.reorderGesture?.sourceIndex
        let base = hostOrigin().x
        for (index, e) in items.enumerated() {
            let rest = restFrame(e)
            restingCenters[ObjectIdentifier(e)] = rest.midX
            let target = state.itemCenter(index, width: rest.width, in: layout)
            set(e, offset: target - (rest.midX + base), scale: nil, transition: index == dragged ? .immediate : transition, fromCenter: centers[e.style.id])
            if index == dragged { updatePickupFrame() }
        }
        restingScale = scale
    }

    private func restingLayoutMoved() -> Bool {
        scale != restingScale || items.contains { restingCenters[ObjectIdentifier($0)] != restFrame($0).midX }
    }

    private func itemIndex(at point: CGPoint) -> Int? {
        guard !items.isEmpty else { return nil }
        if state.allowsReordering {
            return items.indices.min { abs(displayedCenter($0) - point.x) < abs(displayedCenter($1) - point.x) }
        }
        return layout.index(at: point)
    }

    func local(_ p: CGPoint) -> CGPoint? {
        guard let view, let group else { return nil }
        let g = view.absoluteFrame(group)
        return CGPoint(x: p.x - g.minX, y: p.y - g.minY)
    }

    func hits(_ p: CGPoint) -> Bool {
        guard let group, !group.style.disabled, view?.isBusy(group) != true, let local = local(p), !settings.hidden, !items.isEmpty else { return false }
        let bounds = CGRect(origin: .zero, size: size)
        return CGPath(roundedRect: bounds, cornerWidth: min(size.width, size.height) / 2, cornerHeight: min(size.width, size.height) / 2, transform: nil).contains(local)
    }

    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool {
        guard hits(point), let local = local(point) else { return false }
        beginSelection(at: local, timestamp: event.timestamp)
        return gesture != nil
    }

    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard gesture != nil, let local = local(point) else { return false }
        updateSelection(at: local, timestamp: LoomTabGroup.eventTime())
        return true
    }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        guard gesture != nil, let local = local(point) else { return false }
        endSelection(at: local)
        return true
    }

    func beginSelection(at point: CGPoint, timestamp: TimeInterval) {
        _ = updateLensMode()
        guard !settings.hidden, let index = itemIndex(at: point) else { return }
        finishGesture()
        clearPickup()
        let layout = self.layout
        let item = items[index]
        let center = state.allowsReordering ? displayedCenter(index) : layout.itemFrames[index].midX
        let resting = restFrame(item).midX + hostOrigin().x + (offsets[ObjectIdentifier(item)] ?? 0)
        state.press(index, at: point, center: center, resting: resting, timestamp: timestamp, in: layout)
        if gesture?.heldPosition != nil {
            set(item, offset: center - restFrame(item).midX - hostOrigin().x, scale: nil, transition: .immediate)
        }
        if let window = view?.window {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.gesture != nil, event.window === self.view?.window, event.keyCode == 53 else { return event }
                self.cancelSelection(animated: true)
                return nil
            }
            resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.cancelSelection(animated: true)
            }
        }
        updateSelection(animated: true)
        if gesture != nil, state.stretches, !reduceMotion, let group, let layer = group.renderObject as? LoomLayer {
            elasticElement = group
            elasticLayer = layer
            updateElasticSelection(stretch: .zero, spring: .liftOn)
        }
    }

    private func updateElasticSelection(stretch: CGPoint, spring: LoomSpring? = nil) {
        guard let element = elasticElement, let layer = elasticLayer, layer.owner === element, element.renderObject === layer else { return }
        let press = LoomGlassTouch.transform(size: size, tracking: true, stretch: stretch)
        LoomGlassTouch.apply(layer, press, spring: spring)
        view?.followGlassPress(element, press: press, spring: spring)
    }

    private func resetElasticSelection(animated: Bool = false) {
        guard let element = elasticElement, let layer = elasticLayer, layer.owner === element, element.renderObject === layer else {
            if let element = elasticElement { view?.followGlassPress(element, press: nil, spring: nil) }
            elasticElement = nil
            elasticLayer = nil
            return
        }
        let spring: LoomSpring? = animated && layer.pressTransform != nil ? .liftOff : nil
        LoomGlassTouch.apply(layer, nil, spring: spring)
        view?.followGlassPress(element, press: nil, spring: spring)
        if !animated {
            elasticElement = nil
            elasticLayer = nil
        }
    }

    func updateSelection(at point: CGPoint, timestamp: TimeInterval, updatesFrames: Bool = true) {
        guard let start = gesture?.start else { return }
        if state.stretches {
            if reduceMotion {
                resetElasticSelection()
            } else {
                updateElasticSelection(stretch: CGPoint(x: point.x - start.x, y: point.y - start.y))
            }
        }
        switch state.drag(to: point, timestamp: timestamp, in: layout) {
        case .none:
            break
        case .still:
            if state.stretches { updateLens(transition: .immediate) }
        case let .selects(moved):
            if moved || state.stretches { updateSelection(animated: false) }
        case let .reorders(started):
            guard updatesFrames, let source = gesture?.sourceIndex else { return }
            if started {
                if !cursorPushed {
                    NSCursor.closedHand.push()
                    cursorPushed = true
                }
                updateSelection(animated: false)
                startPickup(for: items[source])
            }
            updateItemFrames(transition: reorderTransition)
            updateLens(transition: source == selectedIndex ? .immediate : reorderTransition)
        }
    }

    func endSelection(at point: CGPoint) {
        guard let gesture else { return }
        if gesture.reordersTabs {
            endReorder(at: point)
            return
        }
        if gesture.isDragging {
            updateSelection(at: point, timestamp: LoomTabGroup.now())
        }
        let released = self.gesture ?? gesture
        finishGesture(transition: reorderTransition)
        let choice = state.choose(released)
        updateSelection(animated: true, emitsPreview: false)
        switch choice {
        case let .repeated(index): emit("tabRepeat", [.int(index)])
        case let .selected(index): emit("tabSelect", [.int(index), .bool(gesture.isDragging)])
        }
        emitPreview(animated: true)
    }

    private func endReorder(at point: CGPoint) {
        guard layout.keepsReorder(at: point) else {
            cancelSelection()
            return
        }
        let presentedHost = host.presentation()
        var shown: [String: CGFloat] = [:]
        for e in items {
            guard let l = layer(e) else { continue }
            if let presented = l.presentation(), let presentedHost {
                shown[e.style.id] = presented.convert(presented.bounds, to: presentedHost).midX
            } else {
                shown[e.style.id] = l.convert(l.bounds, to: host).midX
            }
        }
        updateSelection(at: point, timestamp: LoomTabGroup.now(), updatesFrames: false)
        guard let drag = state.reorderGesture else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let source = drag.sourceIndex
        let destination = drag.destination
        let draggedId = items[source].style.id
        let transition = reorderTransition
        state.reorder(drag)
        finishGesture(transition: transition, updateFrames: false)
        if source != destination {
            emit("tabReorder", [.int(source), .int(destination)])
            if let pickupItem, let dragged = items.first(where: { $0.style.id == draggedId }), pickupItem !== dragged {
                layer(pickupItem)?.zPosition = 0
                layer(dragged)?.zPosition = 1
                self.pickupItem = dragged
            }
        }
        updateItemFrames(transition: transition, from: shown)
        updateLens(transition: transition)
    }

    func cancelSelection(animated: Bool = true) {
        guard let gesture else {
            if !animated { resetElasticSelection() }
            if !animated, pickupItem != nil || pickupLens != nil || pickupPlate != nil {
                clearPickup()
                updateLens(transition: .immediate)
            }
            return
        }
        let transition = animated ? reorderTransition : .immediate
        finishGesture(transition: transition)
        if gesture.reordersTabs {
            updateLens(transition: transition)
        } else {
            updateSelection(animated: animated)
        }
    }

    private func finishGesture(transition: LoomSegmentsTransition = .immediate, updateFrames: Bool = true) {
        let previous = state.endGesture()
        resetElasticSelection(animated: transition.duration > 0 && previous != nil && !state.allowsReordering && !reduceMotion)
        if let previous {
            if updateFrames, previous.reordersTabs || previous.heldPosition != nil {
                updateItemFrames(transition: transition)
            }
            if previous.reordersTabs {
                if cursorPushed {
                    NSCursor.pop()
                    cursorPushed = false
                }
                settlePickup(transition: transition)
            }
        }
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }

    private func emit(_ name: String, _ args: [Value]) {
        _ = view?.handle(name, args)
    }

    private func emitPreview(animated: Bool) {
        guard let preview = state.updatePreview() else { return }
        emit("tabPreview", [.int(preview), .bool(animated)])
    }

    func updateSelection(animated: Bool, emitsPreview: Bool = true) {
        let modeChanged = updateLensMode()
        let reduceMotion = self.reduceMotion
        let animated = animated && !reduceMotion && !modeChanged
        for (index, e) in items.enumerated() {
            set(e, offset: nil, scale: state.itemScale(index, nativeLens: lens != nil, reduceMotion: reduceMotion), transition: animated ? .spring(LoomTabGroup.selectionDuration) : .immediate)
        }
        updateLens(transition: animated ? .spring(LoomTabGroup.selectionDuration) : .immediate)
        if emitsPreview { emitPreview(animated: animated) }
    }

    private func lensAnimation(_ transition: LoomSegmentsTransition) -> LoomLensAnimation {
        if case let .easeOut(duration) = transition { return .animated(duration: duration, timingFunction: .easeOut) }
        return transition.lens
    }

    private func updateLens(transition: LoomSegmentsTransition) {
        guard group != nil else { return }
        let hidesResting = state.reorderGesture != nil && !reduceMotion
        pill.isHidden = items.isEmpty
        let lifted = isLifted
        var frame: CGRect
        if state.reorderGesture != nil, items.indices.contains(selectedIndex) {
            let e = items[selectedIndex]
            frame = layout.selectionFrame(over: restFrame(e), at: selectedIndex, offset: offsets[ObjectIdentifier(e)] ?? 0)
        } else {
            frame = layout.selectionFrame(at: state.shownPosition, lifted: lifted, nativeLens: lens != nil)
            frame = frame.offsetBy(dx: -hostOrigin().x, dy: -hostOrigin().y)
        }
        if state.stretches, lifted, let press = elasticLayer?.pressTransform {
            frame = LoomTabGroupLayout.stretched(frame, by: LoomGlassStretch(scaleX: press.m11, scaleY: press.m22, tx: press.m41, ty: press.m42))
        }
        if let lens {
            let sources: [LoomLensSource] = state.reorderGesture != nil || pickupItem != nil ? [] : items.compactMap { e in
                guard let l = layer(e), l.animation(forKey: "loom.tabGroup.transform") == nil else { return nil }
                let f = l.convert(l.bounds, to: host)
                return LoomLensSource(layer: l, frame: f, bounds: l.bounds, magnificationCenter: CGPoint(x: f.midX, y: f.midY))
            }
            lens.layoutHost(host.bounds)
            lens.update(lensFrame: frame, progress: lifted ? 1 : 0, backingScale: scale, animation: lensAnimation(transition), restingBlurRadius: LoomTabGroup.restingBlurRadius, restingTint: tint, sources: sources)
            fade(lens.root, to: hidesResting ? 0 : 1, transition: transition)
            pill.opacity = 0
            liftedPlate.opacity = 0
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pill.cornerRadius = frame.height / 2
        move(pill, to: frame, transition: transition)
        liftedPlate.cornerRadius = frame.height / 2
        move(liftedPlate, to: frame, transition: transition)
        CATransaction.commit()
        fade(pill, to: hidesResting ? 0 : 1, transition: transition)
        fade(liftedPlate, to: lifted ? 1 : 0, transition: transition)
    }

    private func fade(_ l: CALayer, to opacity: Float, transition: LoomSegmentsTransition) {
        guard l.opacity != opacity else { return }
        let from = l.animation(forKey: "opacity") != nil ? (l.presentation()?.opacity ?? l.opacity) : l.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.opacity = opacity
        CATransaction.commit()
        l.removeAnimation(forKey: "opacity")
        guard transition.duration > 0 else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = opacity
        a.duration = transition.duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.add(a, forKey: "opacity")
    }

    private func move(_ l: CALayer, to frame: CGRect, transition: LoomSegmentsTransition) {
        guard l.position != frame.origin || l.bounds.size != frame.size else { return }
        let presented = l.presentation()
        let fromPosition = l.animation(forKey: "position") != nil ? (presented?.position ?? l.position) : l.position
        let fromBounds = l.animation(forKey: "bounds") != nil ? (presented?.bounds ?? l.bounds) : l.bounds
        l.position = frame.origin
        l.bounds = CGRect(origin: .zero, size: frame.size)
        l.removeAnimation(forKey: "position")
        l.removeAnimation(forKey: "bounds")
        guard transition.duration > 0 else { return }
        if fromPosition != frame.origin {
            l.add(animation("position", from: NSValue(point: fromPosition), to: NSValue(point: frame.origin), transition), forKey: "position")
        }
        if fromBounds.size != frame.size {
            l.add(animation("bounds", from: NSValue(rect: CGRect(origin: .zero, size: fromBounds.size)), to: NSValue(rect: l.bounds), transition), forKey: "bounds")
        }
    }

    private func animation(_ key: String, from: Any, to: Any, _ transition: LoomSegmentsTransition) -> CAAnimation {
        if case let .spring(d) = transition { return SegmentsLayer.spring(key, from: from, to: to, duration: d) }
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = transition.duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return a
    }

    @discardableResult
    func updateLensMode() -> Bool {
        let enabled = LoomLensLayers.available && LoomTabGroup.lensEnabled()
        guard requestedLensMode != enabled else { return false }
        requestedLensMode = enabled
        finishGesture()
        clearPickup()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let lens {
            lens.reset()
            lens.root.removeFromSuperlayer()
            self.lens = nil
        }
        if enabled, let lens = LoomLensLayers.make() {
            self.lens = lens
            host.addSublayer(lens.root)
            lens.layoutHost(host.bounds)
        }
        CATransaction.commit()
        for e in items { set(e, offset: nil, scale: 1, transition: .immediate) }
        return true
    }

    private func pickupFrame(for e: Element) -> CGRect? {
        guard let l = layer(e) else { return nil }
        return LoomTabGroupLayout.lifted(l.convert(l.bounds, to: host), nativeLens: lens != nil)
    }

    private func startPickup(for e: Element) {
        guard !reduceMotion else { return }
        clearPickup()
        pickupItem = e
        layer(e)?.zPosition = 1
        guard let frame = pickupFrame(for: e) else { return }
        if lens != nil, let glass = LoomLensLayers.make() {
            pickupLens = glass
            host.addSublayer(glass.root)
            glass.layoutHost(host.bounds)
            glass.update(lensFrame: frame, progress: 1, backingScale: scale, animation: .immediate, restingBlurRadius: 0, restingTint: nil, sources: [])
        } else {
            let plate = LoomLensLayers.plain()
            plate.frame = frame
            plate.cornerRadius = 28
            plate.loomContinuousCorners = true
            plate.backgroundColor = liftedPlate.backgroundColor
            plate.borderColor = liftedPlate.borderColor
            plate.borderWidth = liftedPlate.borderWidth
            plate.shadowColor = liftedPlate.shadowColor
            plate.shadowOpacity = liftedPlate.shadowOpacity
            plate.shadowRadius = liftedPlate.shadowRadius
            plate.shadowOffset = liftedPlate.shadowOffset
            pickupPlate = plate
            host.addSublayer(plate)
        }
    }

    private func updatePickupFrame() {
        guard let e = pickupItem, let frame = pickupFrame(for: e) else { return }
        if let pickupLens {
            pickupLens.update(lensFrame: frame, progress: 1, backingScale: scale, animation: .immediate, restingBlurRadius: 0, restingTint: nil, sources: [])
        }
        if let pickupPlate {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pickupPlate.frame = frame
            CATransaction.commit()
        }
    }

    private func settlePickup(transition: LoomSegmentsTransition) {
        guard pickupLens != nil || pickupPlate != nil, transition.duration > 0 else {
            clearPickup()
            return
        }
        if let pickupLens, let frame = pickupLens.currentFrame {
            pickupLens.update(lensFrame: frame.insetBy(dx: 10, dy: 8), progress: 0, backingScale: scale, animation: lensAnimation(transition), restingBlurRadius: 0, restingTint: nil, sources: [])
        }
        if let pickupPlate { fade(pickupPlate, to: 0, transition: transition) }
        let cleanup = DispatchWorkItem { [weak self] in self?.clearPickup() }
        pickupCleanup = cleanup
        DispatchQueue.main.asyncAfter(deadline: .now() + transition.duration, execute: cleanup)
    }

    private func clearPickup() {
        pickupCleanup?.cancel()
        pickupCleanup = nil
        pickupLens?.reset()
        pickupLens?.root.removeFromSuperlayer()
        pickupLens = nil
        pickupPlate?.removeFromSuperlayer()
        pickupPlate = nil
        if let e = pickupItem { layer(e)?.zPosition = 0 }
        pickupItem = nil
    }
}

extension LoomView {
    func tabGroupChildren(of group: Element, parent: LoomAccessibilityElement) -> [Any] {
        var out: [Any] = []
        var live: [ObjectIdentifier: LoomAccessibilityElement] = [:]
        let exposed = LoomTabGroupElements.exposed(in: group, hasPagers: runtime.hasPagers) { ($0.kind == .segments && $0.renderObject is SegmentsLayer) || accessibilityRole(for: $0) != nil }
        for e in exposed {
            if e.kind == .segments, let layer = e.renderObject as? SegmentsLayer {
                out.append(contentsOf: layer.accessibilityItems(view: self, element: e, parent: parent))
                continue
            }
            let id = ObjectIdentifier(e)
            let ax: LoomAccessibilityElement
            if let cached = parent.tabChildren[id], cached.element === e {
                ax = cached
            } else {
                ax = LoomAccessibilityElement()
                ax.view = self
                ax.element = e
                ax.setAccessibilityParent(parent)
            }
            live[id] = ax
            out.append(ax)
        }
        parent.tabChildren = live
        return out
    }
}
