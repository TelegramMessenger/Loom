import Foundation

struct LoomDrawerState {
    private(set) var isClosing = false
    private(set) var slot = 0
    private var closings = 0

    var panel: String { "panel:\(slot)" }

    mutating func open() { isClosing = false }
    mutating func discard() { isClosing = true }
    mutating func replaceContent() { slot += 1 }

    mutating func close() -> Int? {
        guard !isClosing else { return nil }
        isClosing = true
        closings += 1
        return closings
    }

    func finishes(_ closing: Int) -> Bool { isClosing && closing == closings }
}

struct LoomDrawerTransition: Equatable {
    struct Track: Equatable {
        let closed: CGFloat
        let open: CGFloat
        let entering: Bool

        var target: CGFloat { entering ? open : closed }
        var start: CGFloat { entering ? closed : open }
    }

    let entering: Bool
    let duration: Double
    let slide: Track
    let scrim: Track

    init(entering: Bool, geometry: DrawerGeometry, scrimOpacity: CGFloat, duration: Double) {
        self.entering = entering
        self.duration = duration
        slide = Track(closed: geometry.closedOffset, open: 0, entering: entering)
        scrim = Track(closed: 0, open: scrimOpacity, entering: entering)
    }
}

enum LoomDrawerPointer {
    case down, dragged, up
}

protocol LoomDrawerHost: AnyObject {
    var state: LoomDrawerState { get set }
    var geometry: DrawerGeometry { get }
    var scrimOpacity: CGFloat { get }
    var motionDuration: Double { get }

    func watchKeys(_ watches: Bool)
    func play(_ transition: LoomDrawerTransition, completion: (() -> Void)?)
    func leave()
}

extension LoomDrawerHost {
    func open(attach: () -> Void) {
        state.open()
        attach()
        watchKeys(true)
        play(transition(entering: true), completion: nil)
    }

    func close() {
        guard let closing = state.close() else { return }
        watchKeys(false)
        let transition = transition(entering: false)
        guard transition.duration > 0 else {
            play(transition, completion: nil)
            return leave()
        }
        play(transition) { [weak self] in
            if self?.state.finishes(closing) == true { self?.leave() }
        }
    }

    func discard() {
        state.discard()
        watchKeys(false)
        leave()
    }

    func passesKey(_ code: UInt16, hasCommand: Bool, sameWindow: Bool) -> Bool {
        switch LoomDrawerMotionPlan.keyDisposition(isClosing: state.isClosing, sameWindow: sameWindow, keyCode: code, hasCommand: hasCommand) {
        case .passThrough: return true
        case .swallow: return false
        case .dismiss:
            close()
            return false
        }
    }

    func passesPointer(_ pointer: LoomDrawerPointer, at point: CGPoint) -> Bool {
        guard pointer == .down else { return true }
        if !geometry.panelFrame.contains(point) { close() }
        return false
    }

    private func transition(entering: Bool) -> LoomDrawerTransition {
        LoomDrawerTransition(entering: entering, geometry: geometry, scrimOpacity: scrimOpacity, duration: motionDuration)
    }
}
