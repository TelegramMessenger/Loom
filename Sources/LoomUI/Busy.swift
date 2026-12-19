import AppKit
import LoomCore

struct LoomBusyAnnouncement {
    var active = false
    var spoken = false
    var generation = 0
    var seenGeneration = 0
}

extension LoomView {
    public static var busyLoadingText = "Loading"
    public static var busyDoneText = "Done"
    public static var busyAnnouncementDelay: Double = 0.25

    static func containsBusy(_ e: Element) -> Bool {
        if e.style.hidden { return false }
        if e.style.busy { return true }
        for c in e.children where containsBusy(c) { return true }
        return false
    }

    public var hasBusyElement: Bool { runtime.hasBeenBusy && LoomView.containsBusy(runtime.root) }

    func syncBusyAnnouncement() {
        busyAnnouncement.seenGeneration = runtime.busyGeneration
        let busy = runtime.hasBeenBusy && LoomView.containsBusy(runtime.root)
        guard busy != busyAnnouncement.active else { return }
        busyAnnouncement.active = busy
        busyAnnouncement.generation &+= 1
        if busy {
            busyAnnouncement.spoken = false
            let generation = busyAnnouncement.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + LoomView.busyAnnouncementDelay) { [weak self] in
                guard let self, self.busyAnnouncement.generation == generation, self.busyAnnouncement.active else { return }
                self.busyAnnouncement.spoken = true
                self.announceBusy(LoomView.busyLoadingText)
            }
        } else if busyAnnouncement.spoken {
            busyAnnouncement.spoken = false
            if window?.attachedSheet != nil { return }
            if let key = NSApp.keyWindow, key !== window { return }
            announceBusy(LoomView.busyDoneText)
        }
    }

    private func announceBusy(_ text: String) {
        if let busyAnnouncer {
            busyAnnouncer(text)
            return
        }
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: window ?? NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
