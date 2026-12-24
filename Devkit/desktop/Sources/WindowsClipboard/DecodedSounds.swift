#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import LoomAudioPayload

final class DecodedSounds {
    static let shared = DecodedSounds()
    static let maxKeptBytes = 10 * 48000 * 8

    private let lock = NSLock()
    private let decode: (Data) -> LoomAudioPayload?
    private var kept: [(file: Data, sound: LoomAudioPayload)] = []

    init(decode: @escaping (Data) -> LoomAudioPayload? = DecodedSounds.decode) { self.decode = decode }

    var keptBytes: Int { lock.withLock { kept.reduce(0) { $0 + Self.size($1) } } }

    static func limits(_ container: LoomAudioContainer?) -> LoomAudioLimits {
        let (bytes, seconds) = switch container {
        case .caf: (16 << 20, 180.0)
        case .wav: (4 << 20, 10.0)
        default: (512 << 10, 10.0)
        }
        return LoomAudioLimits(maxFileBytes: bytes, maxSeconds: seconds, maxPayloadBytes: Int(seconds) * 48000 * 8 + LoomAudioPayload.headerSize)
    }

    static func decode(_ file: Data) -> LoomAudioPayload? { try? LoomAudioPayload.decodeFile(file, limits: limits(.sniff(file))) }

    func sound(_ file: Data) -> LoomAudioPayload? {
        if let known = find(file) { return known }
        guard let sound = decode(file) else { return nil }
        keep((file, sound))
        return sound
    }

    private static func size(_ entry: (file: Data, sound: LoomAudioPayload)) -> Int { entry.file.count + entry.sound.byteCount }

    private func find(_ file: Data) -> LoomAudioPayload? {
        lock.withLock {
            guard let index = kept.firstIndex(where: { $0.file == file }) else { return nil }
            let entry = kept.remove(at: index)
            kept.append(entry)
            return entry.sound
        }
    }

    private func keep(_ entry: (file: Data, sound: LoomAudioPayload)) {
        guard Self.size(entry) <= Self.maxKeptBytes else { return }
        lock.withLock {
            guard !kept.contains(where: { $0.file == entry.file }) else { return }
            kept.append(entry)
            var total = kept.reduce(0) { $0 + Self.size($1) }
            while total > Self.maxKeptBytes { total -= Self.size(kept.removeFirst()) }
        }
    }
}
#endif
