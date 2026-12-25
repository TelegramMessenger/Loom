import Foundation
import LoomAudioPayload

struct NotificationTones {
    var folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("\(HostLauncher.applicationID())/notification-tones")

    func playableFile(_ path: String) -> String? {
        guard let folder, let data = HostSounds.read(URL(fileURLWithPath: path)) else { return nil }
        if Self.isWholeNumberWave(data) || Self.isVorbis(data) { return path }
        let copy = folder.appendingPathComponent(String(data.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, radix: 16) + ".wav")
        if FileManager.default.fileExists(atPath: copy.path) { return copy.path }
        do {
            let wave = HostSounds.wave(try HostSounds.decode(data), wholeNumbers: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(wave).write(to: copy, options: .atomic)
            return copy.path
        } catch {
            return nil
        }
    }

    private static func isWholeNumberWave(_ data: Data) -> Bool {
        LoomAudioContainer.sniff(data) == .wav && data.prefix(36).count == 36 && data.dropFirst(12).prefix(4).elementsEqual("fmt ".utf8)
            && data.dropFirst(20).prefix(2).elementsEqual([1, 0]) && [[8, 0], [16, 0]].contains(Array(data.dropFirst(34).prefix(2)))
    }

    private static func isVorbis(_ data: Data) -> Bool {
        data.starts(with: "OggS".utf8) && data.dropFirst(28).prefix(7).elementsEqual([1] + Array("vorbis".utf8))
    }
}
