import Foundation
import LoomCore

extension LoomView {
    public static var busyLoadingText = "Loading"
    public static var busyDoneText = "Done"
    public static var busyAnnouncementDelay: Double = 0.25

    func isBusy(_ e: Element) -> Bool { runtime.hasBusy && e.isInBusySubtree }

    public var hasBusyElement: Bool { runtime.hasBeenBusy && LoomBusyAnnouncement.containsBusy(runtime.root) }

    func syncBusyAnnouncement() {
        switch busyAnnouncement.update(busy: hasBusyElement, generation: runtime.busyGeneration) {
        case let .schedule(generation):
            DispatchQueue.main.asyncAfter(deadline: .now() + LoomView.busyAnnouncementDelay) { [weak self] in
                guard let self, self.busyAnnouncement.beginSpeaking(generation) else { return }
                self.announceBusy(LoomView.busyLoadingText)
            }
        case .done:
            announceBusyDone()
        case .none:
            break
        }
    }
}
