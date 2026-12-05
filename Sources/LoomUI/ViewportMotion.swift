import LoomCore
import LoomPlatform

public enum LoomViewportCurve {
    case curve(LoomCurve)
    case sampled(LoomMotionTrack)
    case platform(LoomViewportPlatformCurve)
}

public struct LoomViewportPlatformCurve {
    let payload: Any
}

public enum LoomCarouselEntry: Equatable { case fromTop, fromBottom }

public struct LoomCarouselPolicy {
    public var margin: CGFloat
    public var entry: LoomCarouselEntry
    public var fadesEnteringRows: Bool

    public init(margin: CGFloat, entry: LoomCarouselEntry, fadesEnteringRows: Bool) {
        self.margin = margin
        self.entry = entry
        self.fadesEnteringRows = fadesEnteringRows
    }
}

public struct LoomViewportMotion {
    public var curve: LoomViewportCurve
    public var duration: Double
    public var keepsPlayingThroughUpdates: Bool
    public var continuesUnderUserScroll: Bool
    public var carousel: LoomCarouselPolicy?

    @available(*, deprecated, renamed: "continuesUnderUserScroll")
    public var continuesUnderTouch: Bool {
        get { continuesUnderUserScroll }
        set { continuesUnderUserScroll = newValue }
    }

    public init(curve: LoomViewportCurve, duration: Double, keepsPlayingThroughUpdates: Bool = false,
                continuesUnderTouch: Bool = false, carousel: LoomCarouselPolicy? = nil) {
        self.init(curve: curve, duration: duration, keepsPlayingThroughUpdates: keepsPlayingThroughUpdates,
                  continuesUnderUserScroll: continuesUnderTouch, carousel: carousel)
    }

    public init(curve: LoomViewportCurve, duration: Double, keepsPlayingThroughUpdates: Bool = false,
                continuesUnderUserScroll: Bool, carousel: LoomCarouselPolicy? = nil) {
        self.curve = curve
        self.duration = duration
        self.keepsPlayingThroughUpdates = keepsPlayingThroughUpdates
        self.continuesUnderUserScroll = continuesUnderUserScroll
        self.carousel = carousel
    }

    var plays: Bool { duration.isFinite && duration > 0 }

    func track(startingAt start: Double) -> LoomMotionTrack? {
        switch curve {
        case let .curve(curve):
            return LoomMotionTrack(curve: curve, begin: start)
        case let .sampled(track):
            return track.starting(at: start)
        case .platform:
            return LoomMotionTrack(curve: .timed(.named("easeOut"), duration: duration, delay: 0), begin: start)
        }
    }
}

public struct LoomAnchoredOutcome {
    public enum Motion: Equatable { case none, inWindow, carousel(fullReplace: Bool) }
    public let motion: Motion
    public let generation: UInt64
    public let clampedAt: LoomScrollEdge?

    static let empty = Self(motion: .none, generation: 0, clampedAt: nil)
}

final class LoomAnchoredPass {
    let scroll: Element
    let target: LoomRowTarget?
    let motion: LoomViewportMotion?
    let transition: LoomAnchoredTransition
    let block: LoomInsertedBlock?
    let offset: CGFloat
    let shown: CGFloat
    let oldInsets: LoomAnchoredInsets
    let oldViewportHeight: CGFloat
    let oldEdgeOffsets: (top: CGFloat, bottom: CGFloat)?
    let oldLayer: ScrollLayer?
    var previousTargetFrame: CGRect?
    var previousPresentedFrame: CGRect?
    var settledWitnesses: [LoomCarouselRow] = []
    var targetScreenY: CGFloat?
    var targetUsesEdge: LoomScrollEdge?
    var clampedAt: LoomScrollEdge?
    var outcome = LoomAnchoredOutcome.empty
    var carousel: LoomCarouselSnapshot?
    var strips: [LoomCarouselStrip] = []
    var incomingWindow: LoomCarouselWindow?
    var entering: [Element] = []
    var fullReplace: Bool?
    var origin: CGFloat?
    var hasViewportTrack = false
    var clock: CFTimeInterval = 0
    var attachments: [Value: LoomAttachmentPassSample] = [:]
    var attachmentDepartures: [(LoomKeyedRowGhost, Float)] = []
    var standalonePositionAnimation: CAAnimation?

    init(view: LoomView, scroll: Element, anchor: LoomTransactionAnchor, target: LoomRowTarget?,
         motion: LoomViewportMotion?, transition: LoomAnchoredTransition, block: LoomInsertedBlock?) {
        self.scroll = scroll
        self.target = target
        self.motion = motion
        self.transition = transition
        self.block = block
        offset = scroll.scrollOffset.y
        shown = view.visualScrollOffset(of: scroll).y
        oldInsets = .init(top: scroll.contentInsetTop, bottom: scroll.contentInsetBottom)
        oldViewportHeight = scroll.frame.height
        oldLayer = scroll.renderObject as? ScrollLayer
        oldEdgeOffsets = target?.passive == true
            ? (scroll.extendedEdgeOffset(top: true), scroll.extendedEdgeOffset(top: false)) : nil
        let key: Value?
        if let target { key = target.key }
        else if case let .row(rowKey, _, _) = anchor { key = rowKey }
        else { key = nil }
        if let key, let previous = view.anchoredRow(key, in: scroll) {
            previousTargetFrame = previous.frame.offsetBy(dx: 0, dy: -offset)
            let presented = previous.frame.offsetBy(dx: 0, dy: -shown)
            if previous.element?.rendered == true, presented.maxY > 0, presented.minY < scroll.frame.height {
                previousPresentedFrame = presented
            } else if let row = previous.element, row.children.contains(where: view.hasRowProjection),
                      presented.maxY > 0, presented.minY < scroll.frame.height {
                previousPresentedFrame = presented
            }
        }
        if target == nil {
            switch anchor {
            case .automatic, .edge:
                settledWitnesses = view.carouselRows(in: scroll, offset: offset, margin: 0)
            case .none, .row:
                break
            }
        }
        if let policy = motion?.carousel, motion?.plays == true {
            carousel = LoomCarouselSnapshot(view: view, scroll: scroll, offset: shown, margin: policy.margin)
        }
    }

    var transitionCurve: LoomCurve? {
        guard case let .animated(duration, curve) = transition, duration.isFinite, duration > 0 else { return nil }
        return curve ?? LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
    }

    var viewport: LoomViewportMotion? {
        if let motion, motion.plays { return motion }
        if target == nil, let curve = transitionCurve { return LoomViewportMotion(curve: .curve(curve), duration: curve.duration) }
        return nil
    }

    func changesScreenTarget(anchor: LoomTransactionAnchor, in view: LoomView) -> Bool {
        if let y = targetScreenY, targetUsesEdge == nil {
            guard let frame = previousTargetFrame else { return true }
            let edge = target?.edge ?? {
                if case let .row(_, _, edge) = anchor { return edge }
                return .top
            }()
            return abs(y - (edge == .top ? frame.minY : frame.maxY)) > 0.01
        }
        if let edge = targetUsesEdge {
            let oldInset = edge == .top ? oldInsets.top : oldInsets.bottom
            let newInset = edge == .top ? scroll.contentInsetTop : scroll.contentInsetBottom
            if let oldEdgeOffsets, abs(offset - (edge == .top ? oldEdgeOffsets.top : oldEdgeOffsets.bottom)) <= 0.01 {
                let oldLine = edge == .top ? oldInset : oldViewportHeight - oldInset
                let newLine = edge == .top ? newInset : scroll.frame.height - newInset
                return abs(newLine - oldLine) > 0.01
            }
            if abs(oldInset - newInset) > 0.01 { return true }
        }
        if !settledWitnesses.isEmpty {
            let ordered = targetUsesEdge == .bottom ? Array(settledWitnesses.reversed()) : settledWitnesses
            for old in ordered {
                guard let row = view.anchoredRow(old.key, in: scroll), row.element === old.element else { continue }
                let before = old.frame.minY - offset
                let after = row.frame.minY - scroll.scrollOffset.y
                return abs(after - before) > 0.01
            }
        }
        return abs(scroll.scrollOffset.y - offset) > 0.01
    }
}

extension LoomView {
    func prepareAnchoredViewportPasses(beginCarouselShift: () -> Void) -> [LoomAnchoredPass] {
        guard !transactionAnchors.isEmpty else { return [] }
        var passes: [LoomAnchoredPass] = []
        for hold in transactionAnchors.values {
            guard let pass = hold.pass else { continue }
            passes.append(pass)
            captureAnchoredAttachments(pass)
            pass.outcome = .init(motion: .none, generation: 0, clampedAt: pass.clampedAt)
            guard let layer = pass.oldLayer, hold.scroll.renderObject as? ScrollLayer === layer else { continue }
            let scroll = hold.scroll
            if pass.target != nil, pass.targetScreenY == nil, pass.targetUsesEdge == nil { continue }
            let running = layer.programmaticScroll
            let changesTarget = pass.changesScreenTarget(anchor: hold.anchor, in: self)
            if running?.viewport != nil, !changesTarget,
               pass.target == nil || pass.viewport != nil || pass.target?.passive == true {
                if pass.target?.passive == true, let window = running?.incomingWindow, scroll.scrollOffset.y != pass.offset {
                    beginCarouselShift()
                    window.shift(by: scroll.scrollOffset.y - pass.offset)
                }
                continue
            }
            let moves = abs(scroll.scrollOffset.y - pass.shown) > 0.01
            let plays = changesTarget && moves && pass.viewport != nil
            if plays, let running, !running.strips.isEmpty {
                pass.strips = running.strips
                for strip in pass.strips { strip.capture(using: running) }
                running.strips = []
            }
            if plays || (pass.target != nil && pass.target?.passive != true) {
                let destination = scroll.scrollOffset.y
                let sticksToBottom = scroll.sticksToBottom
                layerScroll?.cancelTracking(scroll)
                if scroll.scrollOffset.y != destination {
                    setAnchoredOffset(scroll, destination)
                }
                scroll.sticksToBottom = sticksToBottom
                layer.dropGlide()
                layer.cancelReveal()
                layer.dropResiduals()
            } else if changesTarget {
                running?.finish(false)
            }
            guard plays else { continue }
            pass.origin = pass.shown
            pass.hasViewportTrack = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stageCarousel(pass, layer: layer)
            CATransaction.commit()
            for strip in pass.strips {
                for row in strip.rows { parkedCarouselRows[ObjectIdentifier(row)] = row }
            }
            let origin = pass.origin ?? pass.shown
            layer.extendTrail(origin, scroll.scrollOffset.y, until: .infinity)
        }
        return passes
    }

    func installAnchoredViewportPasses(_ passes: [LoomAnchoredPass]) {
        for pass in passes {
            pass.clock = CACurrentMediaTime()
            guard let viewport = pass.viewport, let origin = pass.origin, let layer = pass.oldLayer,
                  pass.scroll.renderObject as? ScrollLayer === layer else {
                removeCarouselStrips(pass.strips)
                continue
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playProgrammaticScroll(pass.scroll, on: layer, from: origin, positionAnimation: viewport.curve.position, completion: nil,
                                   viewport: viewport, strips: pass.strips, start: pass.clock, incomingWindow: pass.incomingWindow)
            CATransaction.commit()
            guard let running = layer.programmaticScroll, running.viewport != nil else {
                removeCarouselStrips(pass.strips)
                continue
            }
            viewportMotionGeneration &+= 1
            pass.clock = running.start
            pass.outcome = .init(motion: pass.fullReplace.map { .carousel(fullReplace: $0) } ?? .inWindow,
                                 generation: viewportMotionGeneration, clampedAt: pass.clampedAt)
        }
    }
}
