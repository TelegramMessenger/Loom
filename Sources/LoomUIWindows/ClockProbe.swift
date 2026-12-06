import UWP
import WindowsFoundation

final class LoomClockProbe {
    struct Sample {
        let clock: Double
        let value: Double
    }

    private let compositor: Compositor
    private let clock: CompositionPropertySet
    private let observe: (Sample) -> Void
    private var tracker: InteractionTracker?
    private var owner: Owner?

    init(compositor: Compositor, clock: CompositionPropertySet, observe: @escaping (Sample) -> Void) {
        self.compositor = compositor
        self.clock = clock
        self.observe = observe
    }

    func follow(_ value: String) {
        let tracker = self.tracker ?? create()
        let expression = try! compositor.createExpressionAnimation("Vector3(clock.t, \(value), 0)")!
        try! expression.setReferenceParameter("clock", clock)
        _ = try! tracker.tryUpdatePositionWithAnimation(expression)
    }

    func stop() {
        try! tracker?.close()
        tracker = nil
        owner = nil
    }

    private func create() -> InteractionTracker {
        let owner = Owner(probe: self)
        let tracker = try! InteractionTracker.createWithOwner(compositor, owner)!
        tracker.minPosition = Vector3(x: -1e7, y: -1e7, z: -1e7)
        tracker.maxPosition = Vector3(x: 1e7, y: 1e7, z: 1e7)
        self.owner = owner
        self.tracker = tracker
        return tracker
    }

    fileprivate func record(_ position: Vector3) {
        observe(Sample(clock: Double(position.x), value: Double(position.y)))
    }

    private final class Owner: IInteractionTrackerOwner {
        weak var probe: LoomClockProbe?

        init(probe: LoomClockProbe) {
            self.probe = probe
        }

        func customAnimationStateEntered(_ sender: InteractionTracker!, _ args: InteractionTrackerCustomAnimationStateEnteredArgs!) throws {}
        func idleStateEntered(_ sender: InteractionTracker!, _ args: InteractionTrackerIdleStateEnteredArgs!) throws {}
        func inertiaStateEntered(_ sender: InteractionTracker!, _ args: InteractionTrackerInertiaStateEnteredArgs!) throws {}
        func interactingStateEntered(_ sender: InteractionTracker!, _ args: InteractionTrackerInteractingStateEnteredArgs!) throws {}
        func requestIgnored(_ sender: InteractionTracker!, _ args: InteractionTrackerRequestIgnoredArgs!) throws {}

        func valuesChanged(_ sender: InteractionTracker!, _ args: InteractionTrackerValuesChangedArgs!) throws {
            probe?.record(args.position)
        }
    }
}
