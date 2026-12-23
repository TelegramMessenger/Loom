import Foundation
import LoomCore

protocol DocumentModalMember: AnyObject {
    var hostWindow: LoomHostWindow { get }
    var isClosing: Bool { get }
    var isPassive: Bool { get }
    var isAttached: Bool { get }
    func state(_ key: String) -> Value?
    func showBlur(_ shown: Value)
    func handOver(_ arguments: [Value])
}

struct ModalInputMonitors {
    private var monitors: [ObjectIdentifier: LoomEventMonitor] = [:]

    mutating func replace(for owner: AnyObject, with make: () -> LoomEventMonitor) {
        remove(for: owner)
        monitors[ObjectIdentifier(owner)] = make()
    }

    mutating func remove(for owner: AnyObject) {
        monitors.removeValue(forKey: ObjectIdentifier(owner))?.cancel()
    }
}

extension LoomDocumentModal.Input {
    init?(_ event: LoomInputEvent, in window: LoomHostWindow) {
        guard event.eventWindow === window else { return nil }
        self.init(keyCode: event.eventKind == .keyDown ? event.keyCode : nil)
    }
}

extension ModalStack where Modal: DocumentModalMember {
    func receives(_ input: LoomDocumentModal.Input, _ modal: Modal, in window: LoomHostWindow) -> Bool {
        modal.isClosing || last(where: { $0.hostWindow === window && input.reaches(passivePreview: $0.isPassive) }) === modal
    }
}

extension LoomDocumentModal {
    static func syncBackdrops<Modal: DocumentModalMember>(among presented: [Modal], in window: LoomHostWindow, changing: Modal, closing: Bool, animated: Bool) {
        let modals = presented.filter { $0.hostWindow === window }
        let items = modals.map { modal -> Value in
            .record(["attached": .bool(modal.isAttached), "full": modal.state("full") ?? .null,
                     "blur": modal.state("blur") ?? .null, "alpha": modal.state("dimAlpha") ?? .null])
        }
        syncBackdrops(items, changing: modals.firstIndex { $0 === changing }, closing: closing, animated: animated) { index, visible in
            modals[index].showBlur(visible)
        } handOver: { index, args in
            modals[index].handOver(args)
        }
    }
}
