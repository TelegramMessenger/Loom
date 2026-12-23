import AppKit
import LoomCore

public struct LoomFlightDrop {
    public var scale: CGFloat
    public var duration: Double
    public var fadeDuration: Double
    public var spring: Bool

    public init(scale: CGFloat = 1, duration: Double = 0.15, fadeDuration: Double? = nil, spring: Bool = false) {
        self.scale = scale
        self.duration = max(0.01, duration)
        self.fadeDuration = max(0.01, fadeDuration ?? duration)
        self.spring = spring
    }

    public static let fade = LoomFlightDrop()

    public static func shrink(to scale: CGFloat, duration: Double, fadeDuration: Double) -> LoomFlightDrop {
        LoomFlightDrop(scale: scale, duration: duration, fadeDuration: fadeDuration, spring: true)
    }
}

public struct LoomFlightLaunch {
    public var id: String
    public var frame: CGRect
    public var cornerRadius: CGFloat
    public var snapshot: CGImage?
    public var snapshotFrame: CGRect?
    public var anchors: [String: CGPoint]
    public var parks: Bool
    public var timeout: Double
    public var drop: LoomFlightDrop
    public weak var conceals: CALayer?

    public init(id: String, frame: CGRect, cornerRadius: CGFloat = 0, snapshot: CGImage? = nil, snapshotFrame: CGRect? = nil,
                anchors: [String: CGPoint] = [:], parks: Bool = false, timeout: Double = 1, drop: LoomFlightDrop = .fade, conceals: CALayer? = nil) {
        self.id = id
        self.frame = frame
        self.cornerRadius = cornerRadius
        self.snapshot = snapshot
        self.snapshotFrame = snapshotFrame
        self.anchors = anchors
        self.parks = parks
        self.timeout = timeout
        self.drop = drop
        self.conceals = conceals
    }
}

final class LoomFlightRecord {
    let serial: Int
    let launch: LoomFlightLaunch
    weak var window: NSWindow?
    var known: [LoomFlightWeakElement]
    var parked: CALayer?
    var caught = false
    var landings = 0
    let launchedAt: CFTimeInterval

    init(serial: Int, launch: LoomFlightLaunch, window: NSWindow, known: [LoomFlightWeakElement]) {
        self.serial = serial
        self.launch = launch
        self.window = window
        self.known = known
        self.launchedAt = CACurrentMediaTime()
    }

    var ghost: String { LoomFlights.ghostPrefix + String(serial) }

    func isKnown(_ element: Element) -> Bool {
        known.contains { $0.element === element }
    }
}

struct LoomFlightWeakElement {
    weak var element: Element?
}

final class LoomFlightLanding {
    let record: LoomFlightRecord
    weak var view: LoomView?
    weak var element: Element?
    let host: LoomPresentationHost
    let until: CFTimeInterval

    init(record: LoomFlightRecord, view: LoomView, element: Element, host: LoomPresentationHost, until: CFTimeInterval) {
        self.record = record
        self.view = view
        self.element = element
        self.host = host
        self.until = until
    }
}

public enum LoomFlights {
    public static let ghostPrefix = "loom.flight:"
    public static let didChangeNotification = Notification.Name("LoomFlightsDidChange")
    public static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static var pending: [LoomFlightRecord] = []
    static var landings: [LoomFlightLanding] = []
    static var overlays: [ObjectIdentifier: LoomPresentationHost] = [:]
    static var serial = 0
    static let dropKey = "loom.flight.drop"
    static let concealKey = "loom.flight.conceal"

    public static func isActive(_ id: String, in window: NSWindow?) -> Bool {
        pending.contains { $0.launch.id == id && $0.window === window } || landings.contains { $0.record.launch.id == id && $0.record.window === window }
    }

    public static func isPending(_ id: String, in window: NSWindow?) -> Bool {
        pending.contains { $0.launch.id == id && $0.window === window }
    }

    public static func isLanding(_ id: String, in window: NSWindow?) -> Bool {
        landings.contains { $0.record.launch.id == id && $0.record.window === window }
    }

    static func ghost(named name: String) -> CGImage? {
        guard name.hasPrefix(ghostPrefix), let serial = Int(name.dropFirst(ghostPrefix.count)) else { return nil }
        return pending.first { $0.serial == serial }?.launch.snapshot ?? landings.first { $0.record.serial == serial }?.record.launch.snapshot
    }

    @discardableResult
    public static func launch(_ launch: LoomFlightLaunch, in window: NSWindow) -> Bool {
        cancel(launch.id, in: window, animated: false)
        guard !reduceMotion(), launch.frame.width > 0, launch.frame.height > 0 else { return false }
        var known: [LoomFlightWeakElement] = []
        if let content = window.contentView {
            for view in loomViews(in: content) where view.runtime.document.hasFlightTargets {
                view.runtime.root?.forEachDescendant { e in
                    if e.style.flightTargetId == launch.id { known.append(LoomFlightWeakElement(element: e)) }
                }
            }
        }
        serial &+= 1
        let record = LoomFlightRecord(serial: serial, launch: launch, window: window, known: known)
        pending.append(record)
        if launch.parks, let snapshot = launch.snapshot, let overlay = overlay(in: window), let layer = overlay.layer {
            let parked = CALayer()
            parked.contents = snapshot
            parked.contentsGravity = .resize
            parked.cornerRadius = launch.cornerRadius
            parked.masksToBounds = launch.cornerRadius > 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            parked.frame = overlay.convert(launch.snapshotFrame ?? launch.frame, from: nil)
            layer.addSublayer(parked)
            CATransaction.commit()
            record.parked = parked
        }
        if let source = launch.conceals { conceal(source) }
        changed()
        let expected = record.serial
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, launch.timeout)) {
            guard let current = pending.first(where: { $0.serial == expected }) else { return }
            drop(current, animated: true)
        }
        return true
    }

    public static func cancel(_ id: String, in window: NSWindow?, animated: Bool) {
        for record in pending where record.launch.id == id && record.window === window {
            drop(record, animated: animated)
        }
        for landing in landings where landing.record.launch.id == id && landing.record.window === window {
            land(landing)
        }
    }

    static func hold(_ value: Value) -> Double {
        guard case let .record(r) = value, let hold = r["hold"]?.asDouble, hold.isFinite else { return 0.5 }
        return min(5, max(0, hold))
    }

    static func content(_ value: Value, in frame: CGRect) -> CGRect {
        guard case let .record(r) = value, let list = r["content"]?.asList, list.count == 4 else { return frame }
        let n = list.map { CGFloat($0.asDouble ?? .nan) }
        guard n.allSatisfy({ $0.isFinite }), n[2] > 0, n[3] > 0 else { return frame }
        return CGRect(x: frame.minX + n[0], y: frame.minY + n[1], width: n[2], height: n[3])
    }

    static func standsIn(_ value: Value) -> Bool {
        guard case let .record(r) = value else { return false }
        return r["standIn"]?.isTruthy == true
    }

    static func loomViews(in root: NSView) -> [LoomView] {
        var found: [LoomView] = []
        var stack = [root]
        while let view = stack.popLast() {
            if let loom = view as? LoomView { found.append(loom) }
            stack.append(contentsOf: view.subviews)
        }
        return found
    }

    static func unclippedHost(frame: CGRect) -> LoomPresentationHost {
        let host = LoomPresentationHost(frame: frame)
        host.layer?.masksToBounds = false
        return host
    }

    static func overlay(in window: NSWindow) -> LoomPresentationHost? {
        guard let content = window.contentView else { return nil }
        let key = ObjectIdentifier(window)
        if let existing = overlays[key], existing.superview === content {
            if content.subviews.last !== existing { content.addSubview(existing, positioned: .above, relativeTo: nil) }
            return existing
        }
        overlays[key]?.removeFromSuperview()
        let created = unclippedHost(frame: content.bounds)
        created.autoresizingMask = [.width, .height]
        content.addSubview(created, positioned: .above, relativeTo: nil)
        overlays[key] = created
        return created
    }

    static func releaseOverlay(_ window: NSWindow?) {
        guard let window else { return }
        let key = ObjectIdentifier(window)
        guard let overlay = overlays[key] else { return }
        let busy = pending.contains { $0.window === window && $0.parked != nil } || landings.contains { $0.record.window === window }
            || overlay.layer?.sublayers?.contains { $0.animation(forKey: dropKey) != nil } == true
        guard !busy else { return }
        overlay.removeFromSuperview()
        overlays[key] = nil
    }

    static func conceal(_ layer: CALayer) {
        LoomLayerConceal.hide([layer], key: concealKey)
    }

    static func reveal(_ record: LoomFlightRecord) {
        guard let source = record.launch.conceals else { return }
        let others = pending.contains { $0 !== record && $0.launch.conceals === source } || landings.contains { $0.record !== record && $0.record.launch.conceals === source }
        if !others { LoomLayerConceal.show([source], key: concealKey) }
    }

    static func drop(_ record: LoomFlightRecord, animated: Bool) {
        pending.removeAll { $0 === record }
        if let parked = record.parked {
            record.parked = nil
            if animated, parked.superlayer != nil {
                CATransaction.begin()
                CATransaction.setCompletionBlock { [weak parked] in
                    parked?.removeFromSuperlayer()
                    releaseOverlay(record.window)
                }
                let group = CAAnimationGroup()
                group.animations = dropAnimations(record.launch.drop)
                group.duration = max(record.launch.drop.duration, record.launch.drop.fadeDuration)
                group.fillMode = .forwards
                group.isRemovedOnCompletion = false
                parked.add(group, forKey: dropKey)
                CATransaction.commit()
            } else {
                parked.removeFromSuperlayer()
            }
        }
        if record.landings == 0 { reveal(record) }
        releaseOverlay(record.window)
        changed()
    }

    static func dropAnimations(_ drop: LoomFlightDrop) -> [CAAnimation] {
        func animation(_ keyPath: String, from: CGFloat, to: CGFloat, duration: Double) -> CAAnimation {
            let basic: CABasicAnimation
            if drop.spring {
                let spring = CASpringAnimation(keyPath: keyPath)
                spring.mass = 3
                spring.stiffness = 1000
                spring.damping = 500
                spring.duration = 0.5
                spring.speed = Float(spring.duration / duration)
                basic = spring
            } else {
                basic = CABasicAnimation(keyPath: keyPath)
                basic.duration = duration
                basic.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            }
            basic.fromValue = from
            basic.toValue = to
            basic.fillMode = .forwards
            basic.isRemovedOnCompletion = false
            return basic
        }
        var animations = [animation("opacity", from: 1, to: 0, duration: drop.fadeDuration)]
        if drop.scale != 1 {
            animations.append(animation("transform.scale", from: 1, to: drop.scale, duration: drop.duration))
        }
        return animations
    }

    static func land(_ landing: LoomFlightLanding) {
        guard let index = landings.firstIndex(where: { $0 === landing }) else { return }
        landings.remove(at: index)
        landing.record.landings -= 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let view = landing.view, let element = landing.element {
            view.setFlightPresentation(element, host: nil)
        }
        landing.host.removeFromSuperview()
        if landing.record.landings == 0 { reveal(landing.record) }
        CATransaction.commit()
        releaseOverlay(landing.record.window)
        changed()
    }

    static func changed() {
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}

enum LoomFlightStandIns {
    struct Entry {
        weak var poster: CALayer?
        weak var image: ImageLayer?
        let until: CFTimeInterval
    }

    static let fadeKey = "loom.flight.standIn"
    static var entries: [Entry] = []
    static var polling = false

    static func watch(_ poster: CALayer, image: ImageLayer, until: CFTimeInterval) {
        entries.append(Entry(poster: poster, image: image, until: until))
        check()
    }

    static func check() {
        let now = CACurrentMediaTime()
        entries.removeAll { entry in
            guard let poster = entry.poster, let image = entry.image, poster.superlayer === image else {
                entry.poster?.removeFromSuperlayer()
                return true
            }
            guard now >= entry.until || hasVisiblePixels(image.contents) else { return false }
            fade(poster)
            return true
        }
        guard !entries.isEmpty, !polling else { return }
        polling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            polling = false
            check()
        }
    }

    static func fade(_ poster: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak poster] in poster?.removeFromSuperlayer() }
        poster.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.1
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        poster.add(fade, forKey: fadeKey)
        CATransaction.commit()
    }

    static func hasVisiblePixels(_ contents: Any?) -> Bool {
        guard let contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return false }
        let image = contents as! CGImage
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return true
        default:
            let size = 8
            let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let sample = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format) else { return false }
            sample.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            guard let made = sample.makeImage(), let data = made.dataProvider?.data as Data?, data.count >= size * size * 4 else { return false }
            return stride(from: 3, to: size * size * 4, by: 4).contains { data[$0] > 0 }
        }
    }
}

extension LoomView {
    @discardableResult
    public func launchFlight(_ id: String, snapshot: CGImage? = nil, snapshotFrame: CGRect? = nil, anchors: [String: CGPoint] = [:],
                             parks: Bool = false, timeout: Double = 1, drop: LoomFlightDrop = .fade, conceals: Bool = false) -> Bool {
        guard let window, let root = runtime.root else { return false }
        var source: Element?
        if root.style.flightSource == id { source = root }
        if source == nil {
            root.forEachDescendant { e in
                if source == nil, e.style.flightSource == id, e.rendered { source = e }
            }
        }
        guard let source else { return false }
        let local = layoutFrame(of: source)
        guard local.width > 0, local.height > 0 else { return false }
        let frame = convert(local, to: nil)
        var image = snapshot
        let layer = source.renderObject as? CALayer
        if image == nil, let layer {
            image = LoomView.renderSnapshot([(layer, local)], union: local, scale: max(1, renderer.scale))
        }
        let launch = LoomFlightLaunch(id: id, frame: frame, cornerRadius: source.style.cornerRadius, snapshot: image,
                                      snapshotFrame: snapshotFrame.map { convert($0, to: nil) },
                                      anchors: anchors.mapValues { convert($0, to: nil) }, parks: parks, timeout: timeout,
                                      drop: drop, conceals: conceals ? layer : nil)
        return LoomFlights.launch(launch, in: window)
    }

    func setFlightPresentation(_ element: Element, host: LoomPresentationHost?) {
        var hosts: [(element: Element, host: LoomPresentationHost)] = renderer.presentations.values.compactMap { value in
            guard let e = value.element, let h = value.host, e !== element else { return nil }
            return (e, h)
        }
        if let host { hosts.append((element, host)) }
        setPresentationHosts(hosts)
    }

    func flushFlights() {
        guard !flushingFlights, !updating, let window else { return }
        guard !LoomFlights.landings.isEmpty || !LoomFlights.pending.isEmpty else { return }
        flushingFlights = true
        defer { flushingFlights = false }
        followFlights()
        guard runtime.document.hasFlightTargets, let root = runtime.root else { return }
        let records = LoomFlights.pending.filter { $0.window === window }
        guard !records.isEmpty else { return }
        var caught = false
        for record in records {
            var found: [Element] = []
            root.forEachDescendant { e in
                guard e.style.flightTargetId == record.launch.id, e.rendered, e.renderObject != nil, !record.isKnown(e) else { return }
                found.append(e)
            }
            let frames = found.map { layoutFrame(of: $0) }
            guard !found.isEmpty, frames.allSatisfy({ $0.width > 0 && $0.height > 0 && visibleRect.contains($0.insetBy(dx: 1, dy: 1)) }) else { continue }
            catchFlight(record, targets: Array(zip(found, frames)), window: window)
            caught = true
        }
        if caught { update(force: false) }
    }

    private func catchFlight(_ record: LoomFlightRecord, targets: [(Element, CGRect)], window: NSWindow) {
        guard let overlay = LoomFlights.overlay(in: window) else { return }
        LoomFlights.pending.removeAll { $0 === record }
        record.caught = true
        let parked = record.parked
        record.parked = nil
        let launch = record.launch
        let source = convert(launch.frame, from: nil)
        let snapshotRect = convert(launch.snapshotFrame ?? launch.frame, from: nil)
        let union = targets.reduce(CGRect.null) { $0.union(LoomFlights.content($1.0.style.flightTarget, in: $1.1)) }
        let since = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        parked?.removeFromSuperlayer()
        for (index, (element, frame)) in targets.enumerated() {
            let hold = LoomFlights.hold(element.style.flightTarget)
            let host = LoomFlights.unclippedHost(frame: overlay.convert(convert(frame, to: nil), from: nil))
            overlay.addSubview(host)
            let landing = LoomFlightLanding(record: record, view: self, element: element, host: host, until: since + hold)
            LoomFlights.landings.append(landing)
            record.landings += 1
            LoomRowMotion.cancelEntrance(of: element, in: self)
            setFlightPresentation(element, host: host)
            func local(_ rect: CGRect) -> [String: Value] {
                ["x": .double(Double(rect.minX - frame.minX)), "y": .double(Double(rect.minY - frame.minY)),
                 "w": .double(Double(rect.width)), "h": .double(Double(rect.height))]
            }
            var anchors: [String: Value] = [:]
            for (name, point) in launch.anchors {
                let p = convert(point, from: nil)
                anchors[name] = .record(["x": .double(Double(p.x - frame.minX)), "y": .double(Double(p.y - frame.minY))])
            }
            var fields = local(source)
            fields["since"] = .double(since)
            fields["r"] = .double(Double(launch.cornerRadius))
            fields["tw"] = .double(Double(frame.width))
            fields["th"] = .double(Double(frame.height))
            fields["anchors"] = .record(LoomRecord(anchors))
            fields["ghost"] = launch.snapshot == nil ? .null : .string(record.ghost)
            fields["snapshot"] = .record(LoomRecord(local(snapshotRect)))
            fields["content"] = .record(LoomRecord(local(LoomFlights.content(element.style.flightTarget, in: frame))))
            fields["union"] = .record(LoomRecord(local(union)))
            fields["count"] = .int(targets.count)
            fields["index"] = .int(index)
            fields["id"] = .string(launch.id)
            var holder: Element? = element
            while let current = holder, current.style.onFlight == nil { holder = current.parent }
            if let holder, let action = holder.style.onFlight {
                runtime.perform(action: action, on: holder, arguments: [.record(LoomRecord(fields))])
            }
            if LoomFlights.standsIn(element.style.flightTarget), let snapshot = launch.snapshot {
                standIn(snapshot, inside: element, union: union, until: since + hold + launch.timeout)
            }
            let expected = ObjectIdentifier(landing)
            DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
                guard let current = LoomFlights.landings.first(where: { ObjectIdentifier($0) == expected }) else { return }
                LoomFlights.land(current)
            }
        }
        CATransaction.commit()
        LoomFlights.changed()
    }

    private func standIn(_ snapshot: CGImage, inside target: Element, union: CGRect, until: CFTimeInterval) {
        guard union.width > 0, union.height > 0 else { return }
        let placed = layoutFrame(of: target).origin
        let shown = rect(of: target).origin
        let shift = CGPoint(x: placed.x - shown.x, y: placed.y - shown.y)
        target.forEachDescendant { child in
            guard child.kind == .image, let image = child.renderObject as? ImageLayer, image.owner === child, image.isSourceBacked, image.superlayer != nil else { return }
            let frame = rect(of: child).offsetBy(dx: shift.x, dy: shift.y).intersection(union)
            guard !frame.isEmpty else { return }
            let poster = CALayer()
            poster.contents = snapshot
            poster.contentsGravity = .resize
            poster.contentsRect = CGRect(x: (frame.minX - union.minX) / union.width, y: (frame.minY - union.minY) / union.height,
                                         width: frame.width / union.width, height: frame.height / union.height)
            poster.frame = image.bounds
            guard attachImagePlaceholder(poster, to: child, clip: image.sourceKey?.options ?? LoomImageOptions()) else { return }
            LoomFlightStandIns.watch(poster, image: image, until: until)
        }
    }

    private func followFlights() {
        let mine = LoomFlights.landings.filter { $0.view === self }
        guard !mine.isEmpty else { return }
        for landing in mine {
            guard let element = landing.element, element.rendered, let overlay = landing.host.superview, let window, landing.record.window === window,
                  renderer.presentations[ObjectIdentifier(element)]?.element === element else {
                LoomFlights.land(landing)
                continue
            }
            let original = renderer.presentations[ObjectIdentifier(element)]?.originalFrame(in: renderer.root)
            let frame = original.map { viewRect(fromProjection: $0) } ?? layoutFrame(of: element)
            let target = overlay.convert(convert(frame, to: nil), from: nil)
            guard target != landing.host.frame else { continue }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            landing.host.frame = target
            CATransaction.commit()
        }
    }
}
