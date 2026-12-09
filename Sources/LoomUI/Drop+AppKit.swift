#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomDropSession {
    convenience init(_ board: NSPasteboard) {
        let types = Set(board.types ?? [])
        var files: [String] = []
        if types.contains(.fileURL), let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            files = urls.map(\.path)
        }
        if files.isEmpty, types.contains(LoomDropSession.filenames), let list = board.propertyList(forType: LoomDropSession.filenames) as? [String] {
            files = list
        }
        var kinds: UInt8 = 0
        if !files.isEmpty { kinds |= DropKinds.files }
        if types.contains(.tiff) || types.contains(.png) { kinds |= DropKinds.image }
        let text = types.contains(.string) ? (board.string(forType: .string) ?? "") : ""
        if types.contains(.string) { kinds |= DropKinds.text }
        self.init(kinds: kinds, files: files, text: text, pasteboard: board.name.rawValue)
    }

    static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, filenames, .tiff, .png, .string]
}

extension LoomView {
    private func dragOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let session = dropSession, session.kinds != 0 else { return [] }
        let p = convert(sender.draggingLocation, from: nil)
        if retarget(session, at: p) {
            updateNow()
            if retarget(session, at: p) { updateNow() }
        }
        return session.targets.isEmpty ? [] : .copy
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        endDropSession()
        dropSession = LoomDropSession(sender.draggingPasteboard)
        return dragOperation(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragOperation(sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        endDropSession()
    }

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        endDropSession()
    }

    public override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropSession != nil
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let session = dropSession else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        let target = hit(runtime.root, p, { self.accepts($0, session.kinds) && $0.style.onDrop != nil })?.0
        if let e = target, let action = e.style.onDrop {
            runtime.perform(action: action, on: e, arguments: session.dropArguments)
        }
        endDropSession()
        return target != nil
    }

    func registerDropDestination() {
        registerForDraggedTypes(LoomDropSession.types)
    }
}
#endif
