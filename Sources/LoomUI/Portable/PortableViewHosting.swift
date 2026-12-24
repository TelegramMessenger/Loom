#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

extension LoomModalMorphContext {
    static func picture(of host: LoomHost, _ rect: CGRect) -> LoomPixelImage? { nil }
}

public extension LoomView {
    static func releaseActivePointerLock() { releasePointerLocks() }

    func reload(context: LoomUIContext, document: Document) { update(context: context, document: document) }

    func mouseMoved(with event: LoomInputEvent) { surface.pointerMoved(event) }
    func mouseExited(with event: LoomInputEvent) { surface.pointerMoved(nil) }

    @discardableResult
    func reveal(id: String, animated: Bool = true, flash: Bool = true) -> Bool {
        if element(id: id) == nil, runtime.realizeRow(withId: id) != nil { updateNow() }
        return element(id: id).map { surface.reveal($0, animated: animated) } ?? false
    }
}
#endif
