import CLoomHost
import Foundation
import LoomCore

public struct DraggedContent: Equatable {
    public struct Picture: Equatable {
        public let type: String
        public let data: Data

        public init?(mimeType: String, data: Data) {
            guard let type = Self.types[mimeType] else { return nil }
            (self.type, self.data) = (type, data)
        }

        static let types = ["image/png": "public.png", "image/tiff": "public.tiff", "image/jpeg": "public.jpeg", "image/webp": "org.webmproject.webp",
                            "image/gif": "com.compuserve.gif", "image/bmp": "com.microsoft.bmp"]
        public static let unread = Picture(mimeType: "image/png", data: Data())
    }

    public var text: String?
    public var picture: Picture?

    public init(text: String? = nil, picture: Picture? = nil) { (self.text, self.picture) = (text, picture) }
}

extension Screen {
    public var files: [String] {
        get { drops.contents.files }
        set { drops.contents = LoomDropContents(kinds: DropKinds.files, files: newValue, board: Self.dragBoard?.name ?? "") }
    }
    public static var dragBoard: (name: String, write: ([String], DraggedContent?) -> Void)?
    private static weak var boardOwner: Screen?
    private static var boardFiles: [String] = []

    private func shieldsDrops(at p: CGPoint) -> Bool {
        guard runtime.dropTargets, document.uses(.aboveNatives) else { return false }
        var targets: [Element] = []
        func gather(_ e: Element) {
            if painter.look(e).hidden { return }
            if e.style.aboveNatives, e.style.onDrop != nil || e.style.onDropHover != nil, !e.style.disabled, hostRaises(e) { targets.append(e) }
            for child in e.children where e.hostsChosenAlternative(child) { gather(child) }
        }
        gather(runtime.root)
        return targets.contains(where: drops.accepts) && targets.reduce(CGRect.null) { $0.union(window($1).bounds(CGRect(origin: .zero, size: $1.frame.size))) }.contains(p)
    }

    private func takesDrops(at p: CGPoint) -> Bool {
        (passesThroughNonInteractive ? hit(p, drops.accepts) != nil : runtime.dropTargets) || dropChild(at: p) != nil
    }

    private func dropChild(at p: CGPoint) -> Screen? {
        guard !nested.isEmpty, !shieldsDrops(at: p) else { return nil }
        var found: Screen?
        _ = hit(p) { e in
            guard e.kind == .media else { return false }
            let id = Painter.source(e)
            found = raised[id].flatMap { $0.presented == nil && $0.screen.shieldsDrops(at: $0.screen.local(p)) ? $0.screen : nil } ?? nested[id].flatMap { $0.takesDrops(at: $0.local(p)) ? $0 : nil }
            return found != nil
        }
        return found
    }

    private func fillBoard() {
        guard parent == nil, Self.boardOwner !== self || Self.boardFiles != files else { return }
        (Self.boardOwner, Self.boardFiles) = (self, files)
        Self.dragBoard?.write(files, nil)
    }

    public func carry(_ content: DraggedContent) {
        drops.contents = LoomDropContents(files: [], hasImage: content.picture != nil, text: content.text, board: Self.dragBoard?.name ?? "")
        (Self.boardOwner, Self.boardFiles) = (self, [])
        Self.dragBoard?.write([], content)
    }

    public func letGoOfFiles() {
        files = []
        guard Self.boardOwner === self else { return }
        Self.boardFiles = []
        Self.dragBoard?.write([], nil)
        Self.boardOwner = nil
    }

    public func dragFiles(to p: CGPoint?) {
        if p != nil { fillBoard() }
        let under = p.flatMap(dropChild)
        if draggedChild !== under { draggedChild?.dragFiles(to: nil) }
        draggedChild = under
        if let under, let p {
            under.drops.contents = drops.contents
            under.dragFiles(to: under.local(p))
        }
        drops.move(over: p.flatMap { hit($0, drops.accepts)?.element }, in: runtime)
        if p == nil { letGoOfFiles() }
        loom_host_redraw()
    }

    @discardableResult
    public func dropFiles(at p: CGPoint) -> Bool {
        dragFiles(to: p)
        var dropped = draggedChild.map { $0.dropFiles(at: $0.local(p)) } ?? false
        if !dropped { dropped = drops.drop(on: hit(p, drops.lands)?.element, in: runtime) }
        dragFiles(to: nil)
        return dropped
    }
}
