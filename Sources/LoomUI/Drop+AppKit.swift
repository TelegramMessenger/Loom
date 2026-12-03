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
    func registerDropDestination() {
        registerForDraggedTypes(LoomDropSession.types)
    }

    private func dragOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        dropAccepted(at: convert(sender.draggingLocation, from: nil)) ? .copy : []
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        beginDropSession(LoomDropSession(sender.draggingPasteboard))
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
        let target = dropTarget(session, at: convert(sender.draggingLocation, from: nil))
        if let e = target { drop(session, on: e) }
        endDropSession()
        return target != nil
    }
}
#endif
