#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import LoomAudioPayload
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class SoundTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-sounds-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testThePlatformPlaysAndStopsASound() throws {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        let file = folder.appendingPathComponent("Звук.wav")
        try silence.write(to: file)
        let sound = try XCTUnwrap(Platform.current.sounds.sound(contentsOf: file, byReference: false))
        try FileManager.default.removeItem(at: file)
        sound.volume = 0
        XCTAssertFalse(sound.stop())
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.stop())
        XCTAssertFalse(sound.stop())
    }

    func testNamesStayInTheMediaFolder() throws {
        let media = folder.appendingPathComponent("Media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        for path in ["Media/Ding.wav", "Media/Windows Notify System Generic.wav", "Outside.wav"] { try silence.write(to: folder.appendingPathComponent(path)) }
        let sounds = HostSounds(media: media)
        XCTAssertNotNil(sounds.makeSound(named: "Ding"))
        XCTAssertNotNil(sounds.makeSound(named: "Glass"))
        for name in ["Missing", "../Outside", "..\\Outside", "C:Ding"] { XCTAssertNil(sounds.makeSound(named: name), name) }
    }

    func testMissingEmptyAndOversizedFilesMakeNoSound() throws {
        let sounds = HostSounds()
        let file = folder.appendingPathComponent("file.wav")
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
        XCTAssertNil(sounds.makeSound(fileURL: folder, byReference: true))
        try Data().write(to: file)
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
        try Data(count: WindowsFeedback.defaultMaxSoundDataBytes + 1).write(to: file)
        XCTAssertNil(sounds.makeSound(fileURL: file, byReference: true))
    }

    func testFormatsThatTelegramUsesAreDecodedHere() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures").standardizedFileURL
        func decoded(_ name: String) throws -> LoomAudioPayload? { try DecodedSounds.decode(Data(contentsOf: fixtures.appendingPathComponent(name))) }
        for name in ["tone.mp3", "tone.flac", "tone.m4a", "tone.aac", "tone.caf"] { XCTAssertGreaterThan(try XCTUnwrap(decoded(name), name).frames, 0, name) }
        for name in ["tone.ogg", "tone.opus", "tone.aiff"] { XCTAssertNil(try decoded(name), name) }
        XCTAssertEqual(DecodedSounds.decode(silence)?.frames, 144)
        for data in [Data(), Data("not a sound".utf8), silence.prefix(50)] { XCTAssertNil(DecodedSounds.decode(data)) }
    }

    func testLongSoundsAreLeftToWindowsUnlessItCannotPlayThem() {
        XCTAssertEqual(DecodedSounds.decode(wave(seconds: 10))?.frames, 80_000)
        XCTAssertNil(DecodedSounds.decode(wave(seconds: 11)))
        XCTAssertEqual(DecodedSounds.decode(caf(seconds: 180))?.frames, 180 * 8000)
        XCTAssertNil(DecodedSounds.decode(caf(seconds: 181)))
    }

    func testASoundIsDecodedOnceAndBrokenDataIsNotKept() {
        var decodes = 0
        let sounds = DecodedSounds {
            decodes += 1
            return DecodedSounds.decode($0)
        }
        XCTAssertEqual(sounds.sound(silence), sounds.sound(silence))
        XCTAssertEqual(decodes, 1)
        for _ in 0..<2 { XCTAssertNil(sounds.sound(Data("not a sound".utf8))) }
        XCTAssertEqual(decodes, 3)
        XCTAssertEqual(sounds.keptBytes, silence.count + LoomAudioPayload.headerSize + 144 * 4)
    }

    func testTheSoundThatRestedLongestMakesRoom() {
        var decodes: [UInt8] = []
        let third = DecodedSounds.maxKeptBytes / 3 - 64
        let sounds = DecodedSounds { file in
            decodes.append(file[0])
            let count = file[0] == 9 ? DecodedSounds.maxKeptBytes / 4 : third / 4
            return LoomAudioPayload(sampleRate: 48000, channels: 1, frames: count, samples: [Float](repeating: 0, count: count))
        }
        for file in [1, 2, 3, 1, 4, 9, 1, 3, 4, 2] as [UInt8] { XCTAssertNotNil(sounds.sound(Data([file]))) }
        XCTAssertEqual(decodes, [1, 2, 3, 4, 9, 2])
        XCTAssertLessThanOrEqual(sounds.keptBytes, DecodedSounds.maxKeptBytes)
    }

    private func number(_ value: Int, _ width: Int) -> Data { Data((0..<width).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }

    private func wave(seconds: Int) -> Data {
        let length = seconds * 16_000
        let format = Data("RIFF".utf8) + number(length + 36, 4) + Data("WAVEfmt ".utf8) + number(16, 4) + number(1, 2) + number(1, 2)
        return format + number(8000, 4) + number(16_000, 4) + number(2, 2) + number(16, 2) + Data("data".utf8) + number(length, 4) + Data(count: length)
    }

    private func caf(seconds: Int) -> Data {
        func big(_ value: Int, _ width: Int) -> Data { Data(number(value, width).reversed()) }
        let length = seconds * 8000
        let format = big(Int(8000.0.bitPattern), 8) + Data("lpcm".utf8) + big(0, 4) + big(1, 4) + big(1, 4) + big(1, 4) + big(8, 4)
        return Data("caff".utf8) + big(1 << 16, 4) + Data("desc".utf8) + big(32, 8) + format + Data("data".utf8) + big(length + 4, 8) + Data(count: length + 4)
    }

    private var silence: Data {
        var wave = Data("RIFF".utf8) + [68, 1, 0, 0] + Data("WAVEfmt ".utf8) + [16, 0, 0, 0, 1, 0, 1, 0, 0xC0, 0x5D, 0, 0, 0x80, 0xBB, 0, 0, 2, 0, 16, 0]
        wave += Data("data".utf8) + [32, 1, 0, 0] + Data(count: 288)
        return wave
    }
}
#endif
