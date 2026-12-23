import CLoomHost
import Foundation
import LoomCore

struct SwipeOption: Equatable {
    let id: String
    let title: String
    let icon: String
    let color: ColorRef?
    let iconColor: ColorRef?
    let textColor: ColorRef?
    let destructive: Bool
    let fill: Bool
    let closeOnUpdate: Bool
    let group: String

    init?(_ value: Value) {
        guard let r = value.fields else { return nil }
        id = r["id"]?.text ?? ""
        title = r["title"]?.text ?? id
        icon = r["icon"]?.asString ?? ""
        color = r["color"].flatMap { ColorRef($0) }
        iconColor = r["iconColor"].flatMap { ColorRef($0) }
        textColor = r["textColor"].flatMap { ColorRef($0) }
        destructive = r["destructive"]?.isTruthy ?? false
        fill = r["fill"]?.isTruthy ?? false
        closeOnUpdate = r["closeOnUpdate"]?.isTruthy ?? false
        group = r["animationGroup"]?.asString ?? id
    }

    static func list(_ value: Value?) -> [SwipeOption] { value?.asList?.compactMap(SwipeOption.init) ?? [] }

    static func fields(_ e: Element) -> LoomRecord? {
        guard !e.style.disabled, e.style.onReveal != nil, case let .record(fields) = e.style.reveal else { return nil }
        return fields
    }

    static func drags(_ fields: LoomRecord) -> Bool { fields["drag"]?.isTruthy == true }

    static func all(_ e: Element) -> [SwipeOption] {
        guard let fields = fields(e), !drags(fields) else { return [] }
        return list(fields["leading"]) + list(fields["trailing"])
    }

    static func side(_ fields: LoomRecord, _ direction: CGFloat, rightToLeft: Bool) -> [SwipeOption] {
        let options = list(fields[(direction > 0) != rightToLeft ? "leading" : "trailing"])
        return rightToLeft ? options.reversed() : options
    }
}

struct SwipeSamples {
    private var samples: [(time: Double, translation: CGFloat)] = []
    var translation: CGFloat { samples.last?.translation ?? 0 }

    mutating func add(_ translation: CGFloat, at time: Double) {
        samples.append((time, translation))
        samples.removeAll { time - $0.time > 0.1 }
    }

    func velocity(at time: Double) -> CGFloat {
        guard let first = samples.first, let last = samples.last, time - last.time <= 0.1, last.time - first.time > 0.008 else { return 0 }
        return (last.translation - first.translation) / CGFloat(last.time - first.time)
    }
}

final class RowSwipe {
    private(set) weak var element: Element?
    let id: String
    let rowSize: CGSize
    let direction: CGFloat
    var lists: [Value]
    var options: [SwipeOption]
    var layout: LoomSwipeLayout
    var motion = LoomSwipeMotion()
    var time: Double
    var samples = SwipeSamples()
    var pressed: Int?
    var aimed = false
    var delivered = false
    var awaitsUpdate = false
    var refills = false

    init(_ e: Element, direction: CGFloat, lists: [Value], options: [SwipeOption], layout: LoomSwipeLayout, time: Double) {
        element = e
        id = e.style.id
        rowSize = e.frame.size
        (self.direction, self.lists, self.options, self.layout, self.time) = (direction, lists, options, layout, time)
        motion.configure(layout.parameters(isDestructive: primary?.destructive ?? false))
    }

    var primary: SwipeOption? { direction > 0 ? options.first : options.last }
    var filling: Bool { motion.state == .filling }

    func catchUp(to now: Double) {
        while now - time > 0.000001, !motion.isAtRest {
            let step = min(1.0 / 120, now - time)
            motion.advance(by: step)
            time += step
        }
        time = max(time, now)
    }

    func button(at p: CGPoint) -> Int? {
        let header = layout.header(motion)
        guard header.strip.contains(p) else { return nil }
        let local = CGPoint(x: p.x - header.strip.minX, y: p.y)
        return options.indices.first {
            let frame = layout.buttonFrame(motion, $0, distance: header.distance)
            return frame.opacity > 0.1 && frame.scale > 0.3 && frame.slot.contains(local)
        }
    }
}

final class RowSwipes {
    private enum Gesture {
        case row
        case drag(Element, SwipeSamples)
        case view(Element, CGFloat)
    }

    private let type: Typesetter
    private let images: Images
    private let clock: Clock
    var perform: (Int32, Element, [Value]) -> Void = { _, _, _ in }
    var reducesMotion: () -> Bool = { false }
    private(set) var open: RowSwipe?
    private var closing: [RowSwipe] = []
    private var gesture: Gesture?

    init(type: Typesetter, images: Images, clock: Clock) {
        (self.type, self.images, self.clock) = (type, images, clock)
    }

    var tracks: Bool { gesture != nil }
    var elements: [Element] { ([open] + closing).compactMap { $0?.element } }

    func swipe(_ e: Element) -> RowSwipe? {
        guard open != nil || !closing.isEmpty else { return nil }
        return open?.element === e ? open : closing.first { $0.element === e }
    }

    func offset(_ e: Element) -> CGFloat {
        swipe(e).map { $0.layout.header($0.motion).offset } ?? 0
    }

    static func claims(_ e: Element, at x: CGFloat) -> Bool {
        guard let fields = SwipeOption.fields(e) else { return false }
        let sides = [fields["leading"], fields["trailing"]]
        guard SwipeOption.drags(fields) ? sides.contains(where: { $0?.isTruthy == true }) : sides.contains(where: { $0?.asList?.isEmpty == false }) else { return false }
        guard let edge = fields["edge"]?.asDouble, edge > 0 else { return true }
        return x <= CGFloat(edge) || x >= e.frame.width - CGFloat(edge)
    }

    func begin(_ e: Element, by dx: CGFloat) -> Bool {
        guard let fields = SwipeOption.fields(e) else { return false }
        let now = clock.now
        guard SwipeOption.drags(fields) else {
            guard let swipe = take(e, fields, direction: dx > 0 ? 1 : -1, now) else { return false }
            swipe.motion.begin()
            swipe.samples = SwipeSamples()
            swipe.samples.add(0, at: now)
            swipe.pressed = nil
            swipe.delivered = false
            gesture = .row
            move(by: dx)
            return true
        }
        guard fields[(dx > 0) != e.rightToLeft ? "leading" : "trailing"]?.isTruthy == true else { return false }
        shut()
        var samples = SwipeSamples()
        samples.add(0, at: now)
        gesture = .drag(e, samples)
        report(e, samples, "began", now)
        move(by: dx)
        return true
    }

    func beginView(_ e: Element, by dx: CGFloat) {
        gesture = .view(e, dx)
    }

    func move(by dx: CGFloat) {
        let now = clock.now
        loom_host_redraw()
        switch gesture {
        case .row:
            guard let swipe = open else { return gesture = nil }
            swipe.catchUp(to: now)
            swipe.samples.add(swipe.samples.translation + dx, at: now)
            swipe.motion.change(translation: Double(swipe.samples.translation * swipe.direction), velocity: Double(swipe.samples.velocity(at: now) * swipe.direction),
                                distanceFromCommitEdge: .greatestFiniteMagnitude, reduceMotion: reducesMotion())
        case .drag(let e, var samples):
            samples.add(samples.translation + dx, at: now)
            gesture = .drag(e, samples)
            report(e, samples, "changed", now)
        case let .view(e, moved): gesture = .view(e, moved + dx)
        case nil: break
        }
    }

    func lift(cancelled: Bool = false) {
        guard let ended = gesture else { return }
        let now = clock.now
        gesture = nil
        loom_host_redraw()
        switch ended {
        case .row:
            guard let swipe = open else { return }
            swipe.catchUp(to: now)
            let translation = Double(swipe.samples.translation * swipe.direction), velocity = Double(swipe.samples.velocity(at: now) * swipe.direction)
            if swipe.motion.end(translation: translation, velocity: velocity, cancelled: cancelled, animated: !reducesMotion()), let option = swipe.primary { deliver(swipe, option) }
        case let .drag(e, samples): report(e, samples, cancelled ? "cancelled" : "ended", now)
        case let .view(e, moved):
            guard !cancelled, abs(moved) > 50, !e.style.disabled, let action = e.style.onSwipe else { return }
            perform(action, e, [.int((moved > 0) != e.rightToLeft ? -1 : 1)])
        }
    }

    @discardableResult
    func close() -> Bool {
        lift(cancelled: true)
        guard let swipe = open, !swipe.filling, swipe.motion.wantsOpen else { return false }
        settle(swipe)
        return true
    }

    func press(_ p: CGPoint, inside: Bool) -> Bool {
        lift(cancelled: true)
        guard let swipe = open else { return false }
        swipe.catchUp(to: clock.now)
        if let index = swipe.button(at: p) {
            swipe.pressed = index
            swipe.aimed = true
            loom_host_redraw()
            return true
        }
        close()
        return inside
    }

    func aim(_ p: CGPoint) {
        guard let swipe = open, let pressed = swipe.pressed else { return }
        swipe.aimed = swipe.button(at: p) == pressed
        loom_host_redraw()
    }

    func release(_ p: CGPoint) {
        guard let swipe = open, let pressed = swipe.pressed else { return }
        swipe.pressed = nil
        loom_host_redraw()
        if swipe.button(at: p) == pressed, swipe.options.indices.contains(pressed) { deliver(swipe, swipe.options[pressed]) }
    }

    func update(root: Element) -> Bool {
        let now = clock.now
        for swipe in ([open] + closing).compactMap({ $0 }) where !sync(swipe, root, now) { drop(swipe) }
        return ([open] + closing).contains { $0?.motion.isAtRest == false }
    }

    private func sync(_ swipe: RowSwipe, _ root: Element, _ now: Double) -> Bool {
        guard let e = swipe.element, e.parent != nil || e === root, sequence(first: e, next: \.parent).allSatisfy({ !$0.style.hidden }), e.style.id == swipe.id, e.frame.size == swipe.rowSize, let fields = SwipeOption.fields(e), !SwipeOption.drags(fields) else { return false }
        let lists = Self.lists(fields)
        if lists != swipe.lists {
            let options = SwipeOption.side(fields, swipe.direction, rightToLeft: e.rightToLeft)
            guard options.map(\.group) == swipe.options.map(\.group), options.map(\.destructive) == swipe.options.map(\.destructive) else { return false }
            swipe.lists = lists
            if options != swipe.options {
                swipe.catchUp(to: now)
                (swipe.options, swipe.pressed) = (options, nil)
                swipe.layout = layout(options, swipe.direction, size: swipe.layout.size, pills: fields["style"]?.asString == "pills")
                swipe.motion.configure(swipe.layout.parameters(isDestructive: swipe.primary?.destructive ?? false))
                if swipe.motion.state == .open || swipe.motion.state == .settling(open: true) {
                    swipe.motion.settle(to: swipe.motion.parameters.openDistance, velocity: swipe.motion.body.velocity, animated: !reducesMotion())
                }
            }
            if swipe.awaitsUpdate { settle(swipe) }
        }
        swipe.catchUp(to: now)
        guard swipe.motion.isAtRest else { return true }
        if swipe.filling, !swipe.refills {
            swipe.refills = true
            clock.schedule(0.3) { [weak self, weak swipe] in
                if let swipe, swipe.filling { self?.settle(swipe) }
            }
        }
        return swipe.filling || swipe.motion.wantsOpen
    }

    private func take(_ e: Element, _ fields: LoomRecord, direction: CGFloat, _ now: Double) -> RowSwipe? {
        if open?.element !== e { shut() }
        if open == nil, let index = closing.firstIndex(where: { $0.element === e }) { open = closing.remove(at: index) }
        if let swipe = open {
            guard !swipe.filling, !swipe.awaitsUpdate else { return nil }
            swipe.catchUp(to: now)
            if abs(swipe.motion.body.value) < 0.1, abs(swipe.motion.body.velocity) < 5, direction != swipe.direction { open = nil }
        }
        if open == nil {
            let options = SwipeOption.side(fields, direction, rightToLeft: e.rightToLeft)
            guard !options.isEmpty else { return nil }
            let size = CGSize(width: max(0, e.frame.width - CGFloat(max(0, fields["trailingInset"]?.asDouble ?? 0))), height: e.frame.height)
            open = RowSwipe(e, direction: direction, lists: Self.lists(fields), options: options,
                            layout: layout(options, direction, size: size, pills: fields["style"]?.asString == "pills"), time: now)
        }
        return open
    }

    private static func lists(_ fields: LoomRecord) -> [Value] { [fields["leading"] ?? .null, fields["trailing"] ?? .null] }

    private func shut() {
        guard let swipe = open else { return }
        open = nil
        closing.append(swipe)
        if !swipe.filling { settle(swipe) }
    }

    private func drop(_ swipe: RowSwipe) {
        if open === swipe {
            open = nil
            if case .row = gesture { gesture = nil }
        }
        closing.removeAll { $0 === swipe }
    }

    private func settle(_ swipe: RowSwipe) {
        swipe.catchUp(to: clock.now)
        swipe.pressed = nil
        swipe.awaitsUpdate = false
        swipe.motion.settle(to: 0, velocity: swipe.filling ? 0 : swipe.motion.body.velocity, animated: !reducesMotion())
        loom_host_redraw()
    }

    private func deliver(_ swipe: RowSwipe, _ option: SwipeOption) {
        guard !swipe.delivered, !swipe.awaitsUpdate, !swipe.filling, let e = swipe.element, let action = e.style.onReveal else { return }
        swipe.delivered = true
        if option.fill {
            swipe.refills = false
            swipe.motion.settle(to: Double(swipe.layout.size.width + 74), velocity: swipe.motion.body.velocity, animated: !reducesMotion(), filling: true)
        } else if option.closeOnUpdate {
            swipe.awaitsUpdate = true
            clock.schedule(0.5) { [weak self, weak swipe] in
                if let swipe, swipe.awaitsUpdate { self?.settle(swipe) }
            }
        } else {
            settle(swipe)
        }
        perform(action, e, [.string(option.id)])
    }

    private func report(_ e: Element, _ samples: SwipeSamples, _ phase: String, _ now: Double) {
        guard let action = e.style.onReveal else { return }
        let side: CGFloat = e.rightToLeft ? -1 : 1, translation = samples.translation * side
        let progress = e.frame.width > 0 ? min(1, max(-1, translation / e.frame.width)) : 0
        perform(action, e, [.record(LoomRecord([
            "phase": .string(phase), "progress": .double(Double(progress)), "translation": .double(Double(translation)),
            "velocity": .double(Double(samples.velocity(at: now) * side)),
        ]))])
    }

    func title(_ option: SwipeOption, inside: Bool) -> TextBlock {
        let face = type.palette.face(FontSpec(size: inside ? 13 : 11, weight: "medium"))
        return type.line(option.title, face, inside ? type.palette.ink(option.iconColor, "white") : type.palette.ink(option.textColor, "secondary"))
    }

    private func layout(_ options: [SwipeOption], _ direction: CGFloat, size: CGSize, pills: Bool) -> LoomSwipeLayout {
        let buttons = options.map { option -> LoomSwipeLayout.Button in
            let icon = option.icon.isEmpty ? nil : images.size(option.icon).map { LoomSwipeLayout.Icon(size: $0) }
            let title = title(option, inside: icon == nil)
            return LoomSwipeLayout.Button(titleSize: CGSize(width: (title.widths.first ?? 0).rounded(.up), height: (title.ascent + title.descent).rounded(.up)), icon: icon)
        }
        let sample = type.line("", type.palette.face(FontSpec(size: 11, weight: "medium")), .clear)
        let metrics = LoomSwipeMetrics.fitting(height: size.height, buttons: buttons, pills: pills, titleLineHeight: CGFloat((sample.ascent + sample.descent).rounded(.up)))
        return LoomSwipeLayout(metrics: metrics, buttons: buttons, direction: direction, size: size, scale: 2)
    }
}

extension Painter {
    func paint(_ swipe: RowSwipe, under e: Element, on canvas: Canvas, at row: Affine) {
        let header = swipe.layout.header(swipe.motion)
        guard header.surfaceOpacity > 0, let fields = SwipeOption.fields(e), let ink = palette.ink(fields["surface"].flatMap { ColorRef($0) }) else { return }
        let inset = CGFloat(fields["surfaceInset"]?.asDouble ?? 3), bounds = CGRect(origin: .zero, size: swipe.layout.size)
        guard bounds.width > 2 * inset, bounds.height > 2 * inset else { return }
        var c = canvas
        c.t = row
        c.alpha *= Double(header.surfaceOpacity)
        c.fill(bounds.insetBy(dx: inset, dy: inset), Radii(fields["surfaceRadius"]?.asDouble ?? 14).clamped(bounds.size), ink)
    }

    func paint(_ swipe: RowSwipe, _ canvas: Canvas) {
        let layout = swipe.layout, header = layout.header(swipe.motion)
        guard header.distance > 0 else { return }
        canvas.clipping(header.strip, Radii()) { strip in
            for index in swipe.direction > 0 ? Array(swipe.options.indices.reversed()) : Array(swipe.options.indices) {
                let frame = layout.buttonFrame(swipe.motion, index, distance: header.distance)
                guard frame.opacity > 0 else { continue }
                let option = swipe.options[index], inside = layout.buttons[index].icon == nil
                let middle = (x: Double(frame.slot.width / 2), y: Double(frame.slot.height / 2)), scale = Double(frame.scale)
                var c = strip
                c.alpha *= Double(frame.opacity)
                c.t = Affine.translation(-middle.x, -middle.y).then(.scale(scale, scale))
                    .then(.translation(middle.x + Double(header.strip.minX + frame.slot.minX), middle.y)).then(strip.t)
                let color = palette.ink(option.color, "accent")
                c.fill(frame.background, Radii(Double(frame.radius)).clamped(frame.background.size), swipe.pressed == index && swipe.aimed ? color.shaded(0.9) : color)
                if !inside {
                    draw(option.icon, c, frame.icon.offsetBy(dx: frame.background.minX, dy: frame.background.minY), Radii(), mode: "fit",
                         current: palette.ink(option.iconColor, "white"), tint: nil)
                }
                c.alpha *= Double(frame.titleOpacity)
                c.text(swipes.title(option, inside: inside), x: Double(frame.title.minX), y: Double(frame.title.minY), width: Double(frame.title.width), align: .center)
            }
        }
    }
}
