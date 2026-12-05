import LoomPlatform
import LoomUICore

extension LoomPaging {
    static func fingerDelta(_ event: LoomScrollEvent) -> CGFloat {
        LoomNavigationView.isScrollInverted ? event.deltaX : -event.deltaX
    }

    mutating func handle(_ event: LoomScrollEvent, canBegin: (CGFloat) -> Bool) -> (consumed: Bool, step: Step) {
        handle(event.pagingInput, fingerDelta: { LoomPaging.fingerDelta(event) }, canBegin: canBegin)
    }
}
