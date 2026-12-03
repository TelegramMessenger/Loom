#if os(iOS)
import LoomPlatform
import LoomCore
import UniformTypeIdentifiers

private final class LoomDropContents {
    var files: [String?]
    var texts: [String?]

    init(count: Int) {
        files = Array(repeating: nil, count: count)
        texts = Array(repeating: nil, count: count)
    }
}

extension LoomDropSession {
    convenience init(_ session: UIDropSession) {
        var kinds: UInt8 = 0
        if session.items.contains(where: { LoomDropSession.fileType($0.itemProvider) != nil }) { kinds |= DropKinds.files }
        if session.canLoadObjects(ofClass: UIImage.self) { kinds |= DropKinds.image }
        if session.canLoadObjects(ofClass: String.self) { kinds |= DropKinds.text }
        self.init(kinds: kinds, files: [], text: "", pasteboard: "")
    }

    static func fileType(_ provider: NSItemProvider) -> String? {
        provider.registeredTypeIdentifiers.first { identifier in
            guard let type = UTType(identifier), !type.conforms(to: .url), type.conforms(to: .data) || type.conforms(to: .directory) else { return false }
            return !type.conforms(to: .text) || provider.hasRepresentationConforming(toTypeIdentifier: identifier, fileOptions: .openInPlace)
        }
    }

    static func load(_ session: UIDropSession, kinds: UInt8, completion: @escaping (LoomDropSession) -> Void) {
        let providers = session.items.map(\.itemProvider)
        let contents = LoomDropContents(count: providers.count)
        let group = DispatchGroup()
        for (index, provider) in providers.enumerated() {
            if let type = fileType(provider) {
                group.enter()
                _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                    let path = url.flatMap(keep)
                    DispatchQueue.main.async {
                        contents.files[index] = path
                        group.leave()
                    }
                }
            }
            if provider.canLoadObject(ofClass: String.self) {
                group.enter()
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    DispatchQueue.main.async {
                        contents.texts[index] = text
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: .main) {
            completion(LoomDropSession(kinds: kinds, files: contents.files.compactMap { $0 }, text: contents.texts.compactMap { $0 }.first ?? "", pasteboard: ""))
        }
    }

    private static func keep(_ url: URL) -> String? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LoomDrops", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: destination)
            return destination.path
        } catch {
            return nil
        }
    }
}

extension LoomView: UIDropInteractionDelegate {
    func registerDropDestination() {
        addInteraction(UIDropInteraction(delegate: self))
    }

    public func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        LoomDropSession(session).kinds != 0
    }

    public func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) {
        beginDropSession(LoomDropSession(session))
    }

    public func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: dropAccepted(at: session.location(in: self)) ? .copy : .cancel)
    }

    public func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        endDropSession()
    }

    public func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        endDropSession()
    }

    public func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        guard let pending = dropSession else { return }
        guard let target = dropTarget(pending, at: session.location(in: self)) else {
            endDropSession()
            return
        }
        dropSession = nil
        LoomDropSession.load(session, kinds: pending.kinds) { [weak self, weak target] loaded in
            guard let self else { return }
            if let target { self.drop(loaded, on: target) }
            self.leaveDropTargets(pending)
        }
    }
}
#endif
