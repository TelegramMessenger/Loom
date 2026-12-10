#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomDropSession {
    convenience init(_ content: LoomDropContent) {
        var kinds: UInt8 = 0
        if !content.files.isEmpty { kinds |= DropKinds.files }
        if content.hasImage { kinds |= DropKinds.image }
        if content.hasText { kinds |= DropKinds.text }
        self.init(kinds: kinds, files: content.files, text: content.text, pasteboard: "")
    }
}

extension LoomView: LoomDropDestination {
    package func dropMoved(_ content: LoomDropContent, at point: CGPoint) -> Bool {
        let session = dropSession ?? LoomDropSession(content)
        dropSession = session
        let p = convert(point, from: nil)
        let field = content.hasText ? textField(at: p) : nil
        if field !== session.field { session.field?.dropPoint = nil }
        session.field = field
        field?.dropPoint = point
        let at = field == nil ? p : nil
        if retarget(session, at: at) {
            updateNow()
            if retarget(session, at: at) { updateNow() }
        }
        return field != nil || !session.targets.isEmpty
    }

    package func dropLeft() {
        dropSession?.field?.dropPoint = nil
        endDropSession()
    }

    package func drop(_ content: LoomDropContent, at point: CGPoint) -> Bool {
        defer { dropLeft() }
        guard let session = dropSession else { return false }
        if let field = session.field { return field.drop(content.text) }
        let p = convert(point, from: nil)
        guard let (e, _) = hit(runtime.root, p, { self.accepts($0, session.kinds) && $0.style.onDrop != nil }), let action = e.style.onDrop else { return false }
        runtime.perform(action: action, on: e, arguments: session.dropArguments)
        return true
    }

    func registerDropDestination() {
        window?.registerDrops?()
    }
}
#endif
