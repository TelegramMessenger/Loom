import Foundation
import LoomCore

extension TabGroupPoses.Pose: Blended {
    func blended(_ to: TabGroupPoses.Pose, _ t: Double) -> TabGroupPoses.Pose {
        TabGroupPoses.Pose(offset: CGFloat(Double(offset).blended(Double(to.offset), t)), scale: CGFloat(Double(scale).blended(Double(to.scale), t)))
    }

    func affine(_ e: Element, _ frame: CGRect) -> Affine {
        let anchor = e.style.transformAnchor, x = Double(frame.minX + frame.width * anchor.x), y = Double(frame.minY + frame.height * anchor.y)
        return Affine.translation(-x, -y).then(.scale(Double(scale), Double(scale))).then(.translation(x + Double(offset), y))
    }
}

extension CGRect: Blended {
    func blended(_ to: CGRect, _ t: Double) -> CGRect { CGRect(origin: origin.blended(to.origin, t), size: size.blended(to.size, t)) }
}

private extension LoomSegmentsTransition {
    var curve: LoomCurve? {
        switch self {
        case .immediate: return nil
        case let .spring(duration): return LoomSlideMotion.curve(over: duration)
        case let .easeOut(duration): return LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        }
    }
}

final class TabGroup {
    static let settleDuration = 0.22
    static let selectionDuration = 0.4

    private let id: String
    private let stateName: String
    private(set) weak var group: Element?
    private(set) weak var container: Element?
    private var items: [Element] = []
    private var state = LoomTabGroupState(elastic: false)
    private var poses = TabGroupPoses()
    private var moves: [ObjectIdentifier: Track<TabGroupPoses.Pose>] = [:]
    private var place = Track(CGRect.zero)
    private var plate = Track(0.0)
    private var isStill = false

    init?(_ document: Document) {
        guard let id = document.meta["tabGroup"]?.asString, !id.isEmpty else { return nil }
        self.id = id
        stateName = document.meta["tabGroupState"]?.asString ?? "tabGroup"
    }

    var isEmpty: Bool { items.isEmpty }
    var isHeld: Bool { state.gesture != nil }

    func sync(_ screen: Screen) {
        guard let found = LoomTabGroupElements(id, in: screen.runtime.root) else {
            cancel(screen, animated: false)
            items = []
            state.removeItems()
            (group, container) = (nil, nil)
            return
        }
        if found.group.style.disabled || screen.isBusy(found.group) { cancel(screen, animated: false) }
        let settings = settings(screen)
        let contents = LoomTabGroupState.Contents(size: LoomFocusTraversal.absoluteFrame(found.group).size, keys: found.items.map(ObjectIdentifier.init), ids: found.items.map(\.style.id))
        let change = state.change(to: settings, contents, groupChanged: group !== found.group)
        if change.cancels { cancel(screen, animated: false) }
        (group, container, items) = (found.group, found.container, found.items)
        state.apply(settings, contents)
        if change.rebuilds {
            poses.keep(contents.keys)
            moves = moves.filter { contents.keys.contains($0.key) }
        }
        if settings.hidden { return }
        if isStill != screen.reducesMotion {
            isStill.toggle()
            cancel(screen, animated: false)
            select(screen, animated: false)
        }
        let refresh = state.refresh(after: change, lensChanged: false, pickedUp: false) { !poses.isPlaced(centers, pixelScale: screen.painter.scale) }
        if refresh.placesItems { placeItems(screen, .immediate) }
        switch refresh.selection {
        case .jumps: select(screen, animated: false)
        case .follows: moveMarker(screen, .immediate)
        case .slides: select(screen, animated: true)
        }
    }

    private func settings(_ screen: Screen) -> LoomTabGroupState.Settings { LoomTabGroupState.Settings(screen.runtime.value(of: stateName) ?? .null) }

    private func local(_ p: CGPoint) -> CGPoint {
        let frame = group.map(LoomFocusTraversal.absoluteFrame) ?? .zero
        return CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)
    }

    private func hits(_ p: CGPoint) -> Bool {
        let size = state.contents.size, radius = min(size.width, size.height) / 2
        let x = min(max(p.x, radius), size.width - radius), y = min(max(p.y, radius), size.height - radius)
        return hypot(p.x - x, p.y - y) <= radius
    }

    func press(_ screen: Screen, at p: CGPoint) -> Bool {
        let p = local(p), layout = layout(screen), now = screen.clock.now
        guard let group, !group.style.disabled, !screen.isBusy(group), hits(p), !settings(screen).hidden,
              let index = state.item(at: p, in: layout, shownCenter: { shownCenter($0, at: now) }) else { return false }
        finish(screen, .immediate)
        let rest = rest(items[index]).midX + origin.x, center = state.allowsReordering ? shownCenter(index, at: now) : layout.itemFrames[index].midX
        state.press(index, at: p, center: center, resting: rest + poses[ObjectIdentifier(items[index])].offset, timestamp: now, in: layout)
        if state.gesture?.heldPosition != nil { pose(items[index], offset: center - rest, .immediate, at: now) }
        select(screen, animated: true)
        return true
    }

    func drag(_ screen: Screen, to p: CGPoint) -> Bool {
        guard isHeld else { return false }
        if case .selects(moved: true) = state.drag(to: local(p), timestamp: screen.clock.now, in: layout(screen)) { select(screen, animated: false) }
        return true
    }

    func release(_ screen: Screen, at p: CGPoint) -> Bool {
        guard let pressed = state.gesture else { return false }
        if pressed.isDragging { _ = drag(screen, to: p) }
        let released = state.gesture ?? pressed
        finish(screen, settling(screen))
        let choice = state.choose(released)
        select(screen, animated: true, previews: false)
        switch choice {
        case let .repeated(index): _ = screen.runtime.handle("tabRepeat", [.int(index)])
        case let .selected(index): _ = screen.runtime.handle("tabSelect", [.int(index), .bool(pressed.isDragging)])
        }
        preview(screen, animated: true)
        return true
    }

    @discardableResult
    func cancel(_ screen: Screen, animated: Bool = true) -> Bool {
        guard isHeld else { return false }
        finish(screen, animated ? settling(screen) : .immediate)
        select(screen, animated: animated)
        return true
    }

    private func settling(_ screen: Screen) -> LoomSegmentsTransition { screen.reducesMotion ? .immediate : .easeOut(Self.settleDuration) }

    private func finish(_ screen: Screen, _ transition: LoomSegmentsTransition) {
        if let ended = state.endGesture(), ended.heldPosition != nil { placeItems(screen, transition) }
    }

    private func preview(_ screen: Screen, animated: Bool) {
        if let index = state.updatePreview() { _ = screen.runtime.handle("tabPreview", [.int(index), .bool(animated)]) }
    }

    private func select(_ screen: Screen, animated: Bool, previews: Bool = true) {
        let still = screen.reducesMotion, animated = animated && !still, transition = animated ? LoomSegmentsTransition.spring(Self.selectionDuration) : .immediate
        for (index, e) in items.enumerated() { pose(e, scale: state.itemScale(index, nativeLens: false, reduceMotion: still), transition, at: screen.clock.now) }
        moveMarker(screen, transition)
        if previews { preview(screen, animated: animated) }
    }

    private func shownCenter(_ index: Int, at time: Double) -> CGFloat {
        let e = items[index]
        return rest(e).midX + origin.x + (moves[ObjectIdentifier(e)]?.value(at: time).offset ?? 0)
    }

    private func layout(_ screen: Screen) -> LoomTabGroupLayout {
        LoomTabGroupLayout(size: state.contents.size, count: items.count, scale: screen.painter.scale, rightToLeft: screen.rightToLeft)
    }

    private var origin: CGPoint {
        guard let group, let container, container !== group else { return .zero }
        let outer = LoomFocusTraversal.absoluteFrame(group), inner = LoomFocusTraversal.absoluteFrame(container)
        return CGPoint(x: inner.minX - outer.minX, y: inner.minY - outer.minY)
    }

    private func rest(_ e: Element) -> CGRect {
        guard let container else { return e.frame }
        let outer = LoomFocusTraversal.absoluteFrame(container)
        return LoomFocusTraversal.absoluteFrame(e).offsetBy(dx: -outer.minX, dy: -outer.minY)
    }

    private var centers: [(item: ObjectIdentifier, center: CGFloat)] { items.map { (ObjectIdentifier($0), rest($0).midX) } }

    private func placeItems(_ screen: Screen, _ transition: LoomSegmentsTransition) {
        let layout = layout(screen), origin = origin.x
        for (index, e) in items.enumerated() {
            let rest = rest(e)
            pose(e, offset: state.itemCenter(index, width: rest.width, in: layout) - rest.midX - origin, transition, at: screen.clock.now)
        }
        poses.place(centers, pixelScale: screen.painter.scale)
    }

    private func pose(_ e: Element, offset: CGFloat? = nil, scale: CGFloat? = nil, _ transition: LoomSegmentsTransition, at time: Double) {
        let id = ObjectIdentifier(e)
        guard poses.set(id, offset: offset, scale: scale) else { return }
        _ = moves[id, default: Track(TabGroupPoses.Pose())].aim(poses[id], transition.curve, at: time)
    }

    private func moveMarker(_ screen: Screen, _ transition: LoomSegmentsTransition) {
        let look = state.pill(in: layout(screen), nativeLens: false, reduceMotion: screen.reducesMotion, origin: origin, press: nil) { (rest(items[$0]), poses[ObjectIdentifier(items[$0])].offset) }
        let fade = transition.duration > 0 ? LoomSegmentsTransition.easeOut(transition.duration).curve : nil
        _ = place.aim(look.frame, transition.curve, at: screen.clock.now)
        _ = plate.aim(Double(look.plate), fade, at: screen.clock.now)
    }

    func pose(of e: Element, at time: Double) -> (pose: TabGroupPoses.Pose, moves: Bool)? {
        guard var move = moves[ObjectIdentifier(e)] else { return nil }
        let pose = move.aim(move.target, nil, at: time)
        moves[ObjectIdentifier(e)] = move.running || pose != TabGroupPoses.Pose() ? move : nil
        return (pose, move.running)
    }

    func marker(at time: Double) -> (frame: CGRect, radius: CGFloat, plate: Double, moves: Bool) {
        let frame = place.aim(place.target, nil, at: time), plate = self.plate.aim(self.plate.target, nil, at: time)
        return (frame, place.target.height / 2, plate, place.running || self.plate.running)
    }
}

extension Painter {
    func drawMarker(_ tabs: TabGroup, _ c: Canvas) {
        guard !tabs.isEmpty else { return }
        let marker = tabs.marker(at: time)
        if marker.moves { again(1.0 / 60) }
        var radii = Radii(Double(marker.radius)).clamped(marker.frame.size)
        radii.isSmooth = true
        let text = palette.ink(.token("text"), "text")
        c.fill(marker.frame, radii, text.opaque(palette.isDark ? 0.12 : 0.08))
        guard marker.plate > 0 else { return }
        let card = palette.ink(.token("card"), "card"), draw = { (c: Canvas) in
            c.shaded(dx: 0, dy: 2, radius: 10, Ink(0, 0, 0, 0.2)) {
                c.fill(marker.frame, radii, card.opaque(0.85))
                c.fill(marker.frame, radii, nil, border: 0.5, borderInk: text.opaque(0.1))
            }
            return true
        }
        let faded = c.moved(0, 0, opacity: marker.plate)
        if marker.plate == 1 || !faded.faded(draw) { _ = draw(faded) }
    }
}
