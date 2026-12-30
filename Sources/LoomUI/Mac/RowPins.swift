import Foundation
import LoomCore
import LoomCoreAnimationCA

final class LoomRowPins: LoomViewPlugin {
    private weak var view: LoomView?
    let changes = LoomPinLayers()
    let follower = LoomGlideFollower(key: "loom.rowPin.glide")
    private var heldOrigin: CGFloat?
    private var motionSerial = 0, placing = false
    private(set) var glide: LoomGlidePath?
    private(set) var rowSlide: (animation: CABasicAnimation, distance: CGFloat)?
    private(set) var transition: (duration: Double, timing: CAMediaTimingFunction)?

    init(view: LoomView) { self.view = view }

    var needs: LoomPluginNeeds { [.transforms, .hitMapping] }
    var blocksScrollFastPath: Bool { false }

    func detach(_ view: LoomView) { follower.stopAll() }

    func shift(for element: Element) -> CGFloat? {
        guard let view, view.rowPinSource != nil, element.style.rowPin != .null else { return nil }
        return changes.layers.keys.first { view.runtime.projectedElement(instance: $0) === element }.flatMap(changes.shift)
    }

    func nextMotionKey() -> String { motionSerial &+= 1; return "loom.rowPin.move.\(motionSerial)" }

    func sourceChanged() {
        follower.stopAll()
        heldOrigin = nil
        rowSlide = nil
        changes.holding = false
        changes.release = nil
        place()
    }

    func prepare() -> LoomPinLayers? {
        let source = view?.rowPinSource
        guard source != nil || changes.source != 0 else { return nil }
        changes.source = source?.runtime.pageSession?.handle?.id ?? 0
        if let source, let scroll = source.rustPage?.pinScroll {
            glide = Self.flightPath(of: scroll, page: source.rustPage)
            changes.presentation = .list([.double(Double(scroll.scrollPosition)), .bool(view?.window == nil || source.isGliding(scroll)),
                                         .bool(rowSlide != nil), .list((glide?.times ?? []).map(Value.double)),
                                         .list((glide?.offsets ?? []).map { .double(Double($0)) })])
        } else {
            glide = nil
            changes.presentation = .null
        }
        return changes
    }

    func hold() {
        guard !changes.holding else { return }
        rowSlide = nil
        heldOrigin = view?.rowPinSource?.rustPage?.pinScroll?.rowMotionOrigin
        place()
        changes.holding = true
    }

    func followRows(_ animation: CABasicAnimation, at origin: CGFloat) {
        if let heldOrigin { rowSlide = (animation, heldOrigin - origin) }
    }

    func release(duration: Double, timing: CAMediaTimingFunction) {
        guard changes.holding else { return }
        heldOrigin = nil
        changes.holding = false
        let animated = duration > 0 && view?.window != nil && !(LoomStandardLibrary.reduceMotionOverride ?? LoomMotionPreferences.reduceMotion)
        if animated {
            transition = (duration, timing)
            changes.release = (duration, .named("easeOut"))
        } else { rowSlide = nil }
        place()
    }

    func finish() {
        transition = nil
        if changes.departing, let slide = rowSlide {
            LoomLayerTransaction.onCompletion { [weak self] in
                guard let self, self.rowSlide?.animation === slide.animation else { return }
                self.rowSlide = nil
                self.place()
            }
        } else { rowSlide = nil }
    }

    func place() {
        view?.rustPage?.whenIdle { [weak self] in
            guard let self, let view = self.view, !self.placing else { return }
            self.placing = true
            defer { self.placing = false }
            view.rustPage?.refreshPins(self)
            view.updateIfPending()
        }
    }

    func scrolled() {
        rowSlide = nil
        place()
    }
}

struct LoomRowPinFollower { weak var view: LoomView? }

extension LoomView {
    private var rowPins: LoomRowPins? { plugin(LoomRowPins.self) }

    public func pinRows(to source: LoomView?) {
        guard rowPinSource !== source else { return }
        if let old = rowPinSource {
            if let observer = rowPinObserver { old.removeScrollObserver(observer) }
            old.rowPinFollowers.removeAll { $0.view == nil || $0.view === self }
        }
        rowPinSource = source
        rowPinObserver = source?.addScrollObserver { [weak self] _ in self?.rowPins?.scrolled() }
        source?.rowPinFollowers.append(LoomRowPinFollower(view: self))
        rowPins?.sourceChanged()
    }

    public func holdRowPins() { rowPins?.hold() }

    func notePinnedRowsRendered() { rowPinFollowers.forEach { $0.view?.rowPins?.place() } }
    func notePinnedRowsGlide() { rowPinFollowers.forEach { $0.view?.rowPins?.place() } }
}
