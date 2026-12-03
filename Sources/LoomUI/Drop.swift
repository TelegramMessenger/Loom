import LoomPlatform
import LoomCore

final class LoomDropSession {
    struct Target {
        weak var element: Element?
    }

    let kinds: UInt8
    let files: [String]
    let text: String
    let pasteboard: String
    var targets: [Target] = []

    init(kinds: UInt8, files: [String], text: String, pasteboard: String) {
        self.kinds = kinds
        self.files = files
        self.text = text
        self.pasteboard = pasteboard
    }

    func hoverArguments(contents: Bool) -> [Value] {
        [DropKinds.list(kinds), .list(contents ? files.map { .string($0) } : []), .string(contents ? text : "")]
    }
    var dropArguments: [Value] { hoverArguments(contents: true) + [.string(pasteboard)] }
}

extension LoomView {
    func registerDropTypesIfNeeded() {
        guard runtime.dropTargets, !dropRegistered else { return }
        dropRegistered = true
        registerDropDestination()
    }

    private func accepts(_ e: Element, _ kinds: UInt8) -> Bool {
        (e.style.onDrop != nil || e.style.onDropHover != nil) && !e.style.disabled && e.style.dropKinds & kinds != 0
    }

    private func dropChain(_ session: LoomDropSession, at p: CGPoint) -> [Element] {
        guard let (top, _) = hit(runtime.root, p, { self.accepts($0, session.kinds) }) else { return [] }
        var chain: [Element] = []
        var e: Element? = top
        while let x = e {
            if accepts(x, session.kinds) { chain.append(x) }
            e = x.parent
        }
        return chain.reversed()
    }

    @discardableResult
    private func retarget(_ session: LoomDropSession, at p: CGPoint?) -> Bool {
        let chain = p.map { dropChain(session, at: $0) } ?? []
        let old = session.targets.compactMap(\.element)
        let left = old.filter { o in !chain.contains { $0 === o } }
        let entered = chain.filter { c in !old.contains { $0 === c } }
        session.targets = chain.map { LoomDropSession.Target(element: $0) }
        let arguments = session.hoverArguments(contents: trust >= .app)
        for e in left.reversed() {
            if let action = e.style.onDropHover { runtime.perform(action: action, on: e, arguments: [.bool(false)] + arguments) }
        }
        for e in entered {
            if let action = e.style.onDropHover { runtime.perform(action: action, on: e, arguments: [.bool(true)] + arguments) }
        }
        return !left.isEmpty || !entered.isEmpty
    }

    func beginDropSession(_ session: LoomDropSession) {
        endDropSession()
        dropSession = session
    }

    func dropAccepted(at p: CGPoint) -> Bool {
        guard let session = dropSession, session.kinds != 0 else { return false }
        if retarget(session, at: p) {
            updateNow()
            if retarget(session, at: p) { updateNow() }
        }
        return !session.targets.isEmpty
    }

    func endDropSession() {
        guard let session = dropSession else { return }
        dropSession = nil
        leaveDropTargets(session)
    }

    func leaveDropTargets(_ session: LoomDropSession) {
        if retarget(session, at: nil) { updateNow() }
    }

    func dropTarget(_ session: LoomDropSession, at p: CGPoint) -> Element? {
        hit(runtime.root, p, { self.accepts($0, session.kinds) && $0.style.onDrop != nil })?.0
    }

    func drop(_ session: LoomDropSession, on e: Element) {
        if let action = e.style.onDrop {
            runtime.perform(action: action, on: e, arguments: session.dropArguments)
        }
    }
}
