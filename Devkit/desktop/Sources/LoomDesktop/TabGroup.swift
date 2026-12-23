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

    init?(_ document: Document) {
        guard let id = document.meta["tabGroup"]?.asString, !id.isEmpty else { return nil }
        self.id = id
        stateName = document.meta["tabGroupState"]?.asString ?? "tabGroup"
    }

    var isEmpty: Bool { items.isEmpty }

    func sync(_ screen: Screen) {
        guard let found = LoomTabGroupElements(id, in: screen.runtime.root) else {
            items = []
            state.removeItems()
            (group, container) = (nil, nil)
            return
        }
        let settings = LoomTabGroupState.Settings(screen.runtime.value(of: stateName) ?? .null)
        let contents = LoomTabGroupState.Contents(size: LoomFocusTraversal.absoluteFrame(found.group).size, keys: found.items.map(ObjectIdentifier.init), ids: found.items.map(\.style.id))
        let change = state.change(to: settings, contents, groupChanged: group !== found.group)
        (group, container, items) = (found.group, found.container, found.items)
        state.apply(settings, contents)
        if change.rebuilds {
            poses.keep(contents.keys)
            moves = moves.filter { contents.keys.contains($0.key) }
        }
        if settings.hidden { return }
        let refresh = state.refresh(after: change, lensChanged: false, pickedUp: false) { !poses.isPlaced(centers, pixelScale: screen.painter.scale) }
        if refresh.placesItems { placeItems(screen, .immediate) }
        switch refresh.selection {
        case .jumps, .follows: moveMarker(screen, .immediate)
        case .slides: moveMarker(screen, screen.reducesMotion ? .immediate : .spring(Self.selectionDuration))
        }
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
        _ = place.aim(look.frame, transition.curve, at: screen.clock.now)
    }

    func pose(of e: Element, at time: Double) -> (pose: TabGroupPoses.Pose, moves: Bool)? {
        guard var move = moves[ObjectIdentifier(e)] else { return nil }
        let pose = move.aim(move.target, nil, at: time)
        moves[ObjectIdentifier(e)] = move.running || pose != TabGroupPoses.Pose() ? move : nil
        return (pose, move.running)
    }

    func marker(at time: Double) -> (frame: CGRect, radius: CGFloat, moves: Bool) {
        (place.aim(place.target, nil, at: time), place.target.height / 2, place.running)
    }
}

extension Painter {
    func drawMarker(_ tabs: TabGroup, _ c: Canvas) {
        guard !tabs.isEmpty else { return }
        let marker = tabs.marker(at: time)
        if marker.moves { again(1.0 / 60) }
        var radii = Radii(Double(marker.radius)).clamped(marker.frame.size)
        radii.isSmooth = true
        c.fill(marker.frame, radii, palette.ink(.token("text"), "text").opaque(palette.isDark ? 0.12 : 0.08))
    }
}
