#if os(Linux) || os(Windows)
import Foundation
import LoomAudio
import LoomAudioPayload
import protocol LoomUI.LoomAudioAssetSource

final class SoundFiles: LoomAudioAssetSource {
    static let mostFiles = 256
    static var advice = ""
    private static var unknown = Set<String>()
    private static var unusable = Set<String>()

    let audioAssetScope = UUID().uuidString
    private let files: [String: URL]
    private let mostBytes: Int
    private let condition = NSCondition()
    private var isStarted = false
    private var waiting: Set<String>
    private var payloads: [String: Data] = [:]

    init(_ source: URL, mostBytes: Int = 128 << 20) throws {
        self.mostBytes = mostBytes
        var isFolder: ObjCBool = false
        let isThere = FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder)
        files = try isThere && isFolder.boolValue ? Self.folder(source) : Self.manifest(source)
        guard files.count <= Self.mostFiles else { throw Failure("--sounds accepts at most \(Self.mostFiles) names") }
        for name in files.keys where !(1...200).contains(name.utf8.count) || name.hasPrefix(".") || name.contains("/") || name.contains("\\") || name.hasPrefix("builtin:") {
            throw Failure("--sounds cannot use the name \(name): it needs 1 to 200 bytes, no slash, no dot at the start and no builtin:")
        }
        waiting = Set(files.keys)
    }

    static func found(_ file: URL) -> SoundFiles? {
        do {
            return try SoundFiles(file)
        } catch {
            if unusable.insert(file.path).inserted { Log.warn("no own sounds: " + ((error as? Failure)?.description ?? "\(file.path) does not map names to files")) }
            return nil
        }
    }

    private static func manifest(_ file: URL) throws -> [String: URL] {
        let folder = file.deletingLastPathComponent()
        return try JSONDecoder().decode([String: String].self, from: read(file, limit: 1 << 20)).mapValues { URL(fileURLWithPath: $0, relativeTo: folder) }
    }

    private static func folder(_ folder: URL) throws -> [String: URL] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles).filter {
            ["wav", "caf", "m4a", "aac", "flac", "mp3"].contains($0.pathExtension.lowercased())
        }
        var names = Dictionary(files.map { ($0.lastPathComponent, $0) }) { first, _ in first }
        for (stem, group) in Dictionary(grouping: files, by: { $0.deletingPathExtension().lastPathComponent }) where group.count == 1 && names[stem] == nil { names[stem] = group[0] }
        return names
    }

    private static func read(_ file: URL, limit: Int) throws -> Data {
        guard let info = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true, let size = info.fileSize, size <= limit else {
            throw Failure("--sounds expected a file of at most \(limit >> 20) MiB at \(file.path)")
        }
        return try Data(contentsOf: file)
    }

    static func reportUnknown(_ name: String) {
        if unknown.count < mostFiles, unknown.insert(name).inserted { Log.warn("no sound \"\(name)\"" + advice) }
    }

    func prepare() {
        condition.lock()
        defer { condition.unlock() }
        guard !isStarted else { return }
        isStarted = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in decode() }
    }

    private func decode() {
        let limits = LoomAudioLibrary.limits(for: .app)
        let names = Dictionary(grouping: files) { $0.value.standardizedFileURL.path }.mapValues { $0.map(\.key).sorted() }
        let order = names.keys.map { (path: $0, size: (try? FileManager.default.attributesOfItem(atPath: $0))?[.size] as? Int ?? 0) }.sorted { ($0.size, $0.path) < ($1.size, $1.path) }
        var left = mostBytes
        for (path, _) in order {
            let list = names[path] ?? []
            var payload: Data?
            do {
                let decoded = try LoomAudioPayload.decodeFile(Self.read(URL(fileURLWithPath: path), limit: limits.maxFileBytes), limits: limits).encoded()
                guard decoded.count <= left else { throw Failure("--sounds holds at most \(mostBytes >> 20) MiB of decoded sound") }
                payload = decoded
                left -= decoded.count
            } catch {
                Log.warn("no sound for \"\(list.joined(separator: "\", \""))\": " + ((error as? Failure)?.description ?? "cannot read \(path) (\(error))"))
            }
            condition.lock()
            for name in list { payloads[name] = payload }
            waiting.subtract(list)
            condition.broadcast()
            condition.unlock()
        }
    }

    func audioPayloadData(named name: String) -> Data? {
        guard files[name] != nil else {
            Self.reportUnknown(name)
            return nil
        }
        prepare()
        condition.lock()
        defer { condition.unlock() }
        while waiting.contains(name) { condition.wait() }
        return payloads[name]
    }
}
#endif
