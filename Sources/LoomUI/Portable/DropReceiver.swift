import Foundation
import LoomCore

protocol LoomDropReceiver: AnyObject {
    associatedtype Drag
    associatedtype Operation: OptionSet

    static var dropCopy: Operation { get }
    var runtime: LoomRuntime { get }
    var dropSession: LoomDropSession? { get set }
    var hasDropInput: Bool { get }

    func dropContents(_ drag: Drag) -> LoomDropContents
    func dropElement(under drag: Drag, where accepts: (Element) -> Bool) -> Element?
    func hostDropOperation(_ drag: Drag) -> Operation?
    func performHostDrop(_ drag: Drag) -> Bool?
    func inputDropOperation(_ drag: Drag) -> Operation?
    func performInputDrop(_ drag: Drag) -> Bool?
    func endHostDrop()
    func endInputDrop()
    func relayoutDrop()
    func dropPoint(_ drag: Drag) -> CGPoint
    func rect(of element: Element) -> CGRect
    func scroll(_ list: Element, on distance: CGFloat)
}

extension LoomDropReceiver {
    func dropEntered(_ drag: Drag) -> Operation {
        if let operation = hostDropOperation(drag) ?? inputDropOperation(drag) { return operation }
        endDropSession()
        dropSession = LoomDropSession(dropContents(drag))
        return hoverDrop(drag)
    }

    func dropMoved(_ drag: Drag) -> Operation {
        guard let operation = hostDropOperation(drag) ?? inputDropOperation(drag) else { return hoverDrop(drag) }
        dropSession?.rest()
        return operation
    }

    func dropEnded() {
        endHostDrop()
        endInputDrop()
        endDropSession()
    }

    func dropPrepared(_ drag: Drag) -> Bool {
        if let operation = hostDropOperation(drag) { return !operation.isEmpty }
        return dropSession != nil || hasDropInput
    }

    func dropPerformed(_ drag: Drag) -> Bool {
        if let handled = performHostDrop(drag) { return handled }
        if let handled = performInputDrop(drag) {
            endInputDrop()
            return handled
        }
        guard let session = dropSession else { return false }
        let taken = session.drop(on: dropElement(under: drag, where: session.lands), in: runtime)
        endDropSession()
        return taken
    }

    private func hoverDrop(_ drag: Drag) -> Operation {
        guard let session = dropSession else { return [] }
        let taken = session.hover(in: runtime, over: { dropElement(under: drag, where: session.accepts) }, relayout: relayoutDrop)
        session.scroll(at: dropPoint(drag), in: rect) { [weak self] list, distance in
            self?.scroll(list, on: distance)
            _ = self?.hoverDrop(drag)
        }
        return taken ? Self.dropCopy : []
    }

    private func endDropSession() {
        guard let session = dropSession else { return }
        dropSession = nil
        if session.move(over: nil, in: runtime) { relayoutDrop() }
    }
}
