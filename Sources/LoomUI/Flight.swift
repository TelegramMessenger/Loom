import Foundation
import LoomCore
import LoomCoreAnimationCA

final class LoomFlightLanding: LoomFlightLandingEntry {
    let record: LoomFlightRecord
    weak var view: LoomView?
    weak var element: Element?
    let host: LoomPresentationHost

    init(record: LoomFlightRecord, view: LoomView, element: Element, host: LoomPresentationHost) {
        self.record = record
        self.view = view
        self.element = element
        self.host = host
    }
}

private final class MacFlightHost: LoomFlightHost {
    private weak var window: LoomHostWindow?

    init(_ window: LoomHostWindow) { self.window = window }

    func launch(_ launch: LoomFlightLaunch) -> Bool { self.launch(launch, known: [], concealsElement: nil) }

    func launch(_ launch: LoomFlightLaunch, known: [LoomFlightWeakElement], concealsElement: Element?) -> Bool {
        guard let window else { return false }
        let record = LoomFlights.registry.launch(launch, in: window, known: known, concealedElement: concealsElement)
        if launch.parks { record.parked = LoomFlights.park(launch, in: window) }
        if let source = launch.conceals?.appKitLayer { LoomLayerConceal.hide([source], key: LoomFlights.concealKey) }
        LoomFlights.notifyChanged()
        let expected = record.serial
        DispatchQueue.main.asyncAfter(deadline: .now() + launch.wait) {
            guard let current = LoomFlights.pending.first(where: { $0.serial == expected }) else { return }
            LoomFlights.drop(current, animated: true)
        }
        return true
    }

    func cancel(_ id: String, animated: Bool) {
        for record in LoomFlights.pending where record.isFlight(id, in: window) { LoomFlights.drop(record, animated: animated) }
        for landing in LoomFlights.landings where landing.record.isFlight(id, in: window) { LoomFlights.land(landing) }
    }

    func isPending(_ id: String) -> Bool { LoomFlights.registry.isPending(id, in: window) }
    func isLanding(_ id: String) -> Bool { LoomFlights.registry.isLanding(id, in: window) }
}

extension LoomFlights {
    static var registry = LoomFlightRegistry<LoomFlightLanding>()
    static var pending: [LoomFlightRecord] { registry.pending }
    static var landings: [LoomFlightLanding] { registry.landings }
    static let concealKey = "loom.flight.conceal"

    static func defaultHost(_ window: LoomHostWindow) -> LoomFlightHost? { MacFlightHost(window) }

    static func ghost(named name: String) -> LoomPixelImage? {
        registry.snapshot(named: name)
    }

    static func reveal(_ record: LoomFlightRecord) {
        guard let source = registry.revealed(by: record)?.appKitLayer else { return }
        LoomLayerConceal.show([source], key: concealKey)
    }

    static func drop(_ record: LoomFlightRecord, animated: Bool) {
        registry.take(record)
        if let parked = record.parked {
            record.parked = nil
            if animated {
                fadeParked(parked, record.launch.drop) { releaseOverlay(record.window) }
            } else {
                parked.removeFromSuperlayer()
            }
        }
        reveal(record)
        releaseOverlay(record.window)
        notifyChanged()
    }

    static func land(_ landing: LoomFlightLanding) {
        guard registry.finish(landing) else { return }
        LoomLayerTransaction.still {
            if let view = landing.view, let element = landing.element {
                view.setFlightPresentation(element, host: nil)
            }
            landing.host.removeFromSuperview()
            reveal(landing.record)
        }
        releaseOverlay(landing.record.window)
        notifyChanged()
    }
}

extension LoomView {
    func flightSnapshot(of source: Element, local: CGRect) -> LoomPixelImage? {
        guard let layer = (source.renderObject as? LoomHostLayer)?.appKitLayer else { return nil }
        return LoomView.renderSnapshot([LoomSnapshotLayer(layer, frame: local)], union: local, scale: max(1, renderer.scale))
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
        guard !flushingFlights, !updating, let window, !LoomFlights.registry.isEmpty else { return }
        flushingFlights = true
        defer { flushingFlights = false }
        followFlights()
        guard runtime.document.hasFlightTargets, let root = runtime.root else { return }
        let records = LoomFlights.pending.filter { $0.window === window }
        guard !records.isEmpty else { return }
        var caught = false
        for record in records {
            let spots = LoomFlightArrival.spots(for: record, in: root, visible: visibleRect, frame: layoutFrame)
            guard !spots.isEmpty else { continue }
            catchFlight(record, at: spots, window: window)
            caught = true
        }
        if caught { update(force: false) }
    }

    private func catchFlight(_ record: LoomFlightRecord, at spots: [LoomFlightArrival.Spot], window: LoomHostWindow) {
        guard let overlay = LoomFlights.overlay(in: window) else { return }
        LoomFlights.registry.take(record)
        let parked = record.parked
        record.parked = nil
        let arrival = LoomFlightArrival(of: record, at: spots, since: LoomTraceClock.uptime(), rect: { convert($0, from: nil) }, point: { convert($0, from: nil) })
        LoomLayerTransaction.begin(animated: false)
        parked?.removeFromSuperlayer()
        for (index, spot) in spots.enumerated() {
            let host = LoomFlights.unclippedHost(frame: overlay.convert(convert(spot.frame, to: nil), from: nil))
            overlay.addSubview(host)
            let landing = LoomFlightLanding(record: record, view: self, element: spot.element, host: host)
            LoomFlights.registry.add(landing)
            LoomRowMotion.cancelEntrance(of: spot.element, in: self)
            setFlightPresentation(spot.element, host: host)
            if let handler = spot.element.flightHandler {
                runtime.perform(action: handler.action, on: handler.element, arguments: [.record(arrival.landing(at: index, of: record))])
            }
            if spot.target.standsIn, let snapshot = record.launch.snapshot {
                standIn(snapshot, inside: spot.element, of: arrival, until: arrival.standInEnd(at: spot, of: record))
            }
            let expected = ObjectIdentifier(landing)
            DispatchQueue.main.asyncAfter(deadline: .now() + spot.target.hold) {
                guard let current = LoomFlights.landings.first(where: { ObjectIdentifier($0) == expected }) else { return }
                LoomFlights.land(current)
            }
        }
        LoomLayerTransaction.commit()
        LoomFlights.notifyChanged()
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
            LoomLayerTransaction.still { landing.host.frame = target }
        }
    }
}
