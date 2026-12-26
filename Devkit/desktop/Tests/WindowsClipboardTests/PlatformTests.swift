#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class PlatformTests: XCTestCase {
    #if os(Windows)
    func testCameraSessionsWaitForStartBeforeRequestingAccess() throws {
        let platform = WindowsPlatform(FakeOwner())
        XCTAssertTrue(platform.captureDevices === platform.captureDevices)
        let first = try XCTUnwrap(platform.makeCameraSession(uniqueID: "missing"))
        let second = try XCTUnwrap(platform.makeCameraSession(uniqueID: "missing"))
        XCTAssertFalse(first === second)
        first.stop()
        second.stop()
    }

    func testTheSystemProxyComesFromWindows() {
        XCTAssertTrue(WindowsPlatform(FakeOwner()).systemProxy as? WindowsSystemProxy === WindowsSystemProxy.system)
    }
    #endif

    func testRegistryAndNamedBoards() {
        let saved = Platform.current
        defer { Platform.install(saved) }
        let owner = FakeOwner()
        Platform.install(WindowsPlatform(owner))
        let host = Platform.current
        let general = host.pasteboard
        let helper = IsolatedHelper(name: "helper", operations: [.echo])
        XCTAssertTrue(host.isolatedService(helper) === host.isolatedService(helper))
        XCTAssertTrue(general.copy("system 👋"))
        XCTAssertFalse(WindowsPlatform.copy("bad\0value"))
        XCTAssertEqual(owner.published, [.text])
        XCTAssertEqual(general.string(forType: .string), "system 👋")
        XCTAssertTrue(WindowsPlatform.copy("system 👋"))
        let count = general.changeCount
        let drag = host.pasteboard(named: "drag")
        XCTAssertTrue(drag.copy("local"))
        XCTAssertTrue(host.pasteboard(named: "drag") === drag)
        XCTAssertEqual(host.pasteboard(named: "drag").string(forType: .string), "local")
        XCTAssertNil(host.pasteboard(named: "other").string(forType: .string))
        XCTAssertEqual(general.changeCount, count)
        XCTAssertEqual(general.string(forType: .string), "system 👋")
        XCTAssertEqual(Clipboard(owner).text, "system 👋")
        XCTAssertEqual(host.screens.captureAvailable, host.screenSharing != nil)
    }

    func testServicesWithoutAWindowsVersionComeFromTheInstalledPlatform() {
        let base = Platform.current
        let platform = WindowsPlatform(FakeOwner())
        #if os(Windows)
        XCTAssertTrue(platform.userVerification is WindowsUserVerification)
        XCTAssertEqual(platform.biometricsAvailable, platform.userVerification.biometry.isAvailable)
        XCTAssertTrue(platform.filePreviews is WindowsFilePreviews)
        XCTAssertTrue(platform.screenSharing is WindowsScreenSharing && !platform.screens.captureAvailable)
        #else
        XCTAssertTrue(platform.userVerification === base.userVerification)
        XCTAssertEqual(platform.biometricsAvailable, base.biometricsAvailable)
        XCTAssertTrue(platform.filePreviews === base.filePreviews)
        #endif
        XCTAssertTrue(platform.mapSnapshots === base.mapSnapshots)
        XCTAssertTrue(platform.formulaFonts === base.formulaFonts)
        XCTAssertEqual(platform.distanceString(meters: 1_500), base.distanceString(meters: 1_500))
        let sound = PlatformAACEncoderConfiguration(outputSampleRate: 48_000, outputChannels: 2, bitRate: 128_000)
        XCTAssertEqual(platform.makeAACEncoder(sound) == nil, base.makeAACEncoder(sound) == nil)
        let video = PlatformH264EncoderConfiguration(width: 320, height: 240, frameRate: 30, keyFrameInterval: 30, bitRate: 500_000, timescale: 600)
        XCTAssertEqual(platform.makeH264Encoder(video) == nil, base.makeH264Encoder(video) == nil)
    }

    #if os(Windows)
    func testTheWindowKeepsTheServicesOfTheProgram() {
        let saved = Platform.current, audio = HeadlessAudio()
        defer { Platform.install(saved) }
        let program = Platform.headless(audio: audio)
        Platform.install(program)
        let helper = IsolatedHelper(name: "helper", operations: [.echo])
        for _ in 0 ..< 2 {
            WindowsPlatform.install()
            XCTAssertTrue((Platform.current as? WindowsPlatform)?.base === program)
            XCTAssertTrue(Platform.current.audio === audio)
            XCTAssertFalse(Platform.current.isolatedService(helper) === program.isolatedService(helper))
        }
    }
    #endif

    func testIdleTimeComesFromTheReadings() {
        let input = WindowsPlatform(FakeOwner(), idle: { 90 }).input
        XCTAssertEqual(input.idleTime, 90)
        XCTAssertEqual(input.interactionIdleTime, 90)
    }

    func testDrivePathDoesNotAdvertiseURL() {
        let owner = FakeOwner()
        let board = WindowsPlatform(owner).pasteboard
        let path = #"C:\Users\A\report.txt"#
        XCTAssertTrue(Clipboard(owner).copy(path))
        XCTAssertEqual(board.types, [.string])
        XCTAssertEqual(board.availableType(from: [.url, .string]), .string)
        XCTAssertNil(board.string(forType: .url))
        XCTAssertEqual(board.string(forType: .string), path)
    }

    func testFormatPriorityAndOwnershipChange() throws {
        let owner = FakeOwner()
        let board = WindowsPlatform(owner).pasteboard
        board.declareTypes([.url, .string])
        board.addTypes([.png, .png])
        XCTAssertNil(board.availableType(from: [.url, .string, .png]))
        XCTAssertTrue(board.setString("https://example.org/", forType: .url))
        XCTAssertEqual(board.string(forType: .string), "https://example.org/")
        XCTAssertTrue(board.setString("website", forType: .string))
        XCTAssertTrue(board.setData(Data([1, 2, 3]), forType: .png))
        XCTAssertTrue(board.canReadImage)
        XCTAssertEqual(board.availableType(from: [.html, .png, .string]), .png)
        XCTAssertEqual(board.availableType(from: [.string, .url]), .string)
        XCTAssertEqual(board.string(forType: .string), "website")
        XCTAssertEqual(board.string(forType: .url), "https://example.org/")
        XCTAssertEqual(board.data(forType: .png), Data([1, 2, 3]))
        XCTAssertFalse(board.setData(Data([0xff]), forType: .string))
        XCTAssertTrue(Clipboard(owner).copy("another app"))
        XCTAssertFalse(board.setData(Data([4]), forType: .png))
        XCTAssertEqual(board.types, [.string])
        XCTAssertEqual(board.string(forType: .string), "another app")
        XCTAssertTrue(board.copy("replacement"))
        XCTAssertNil(board.data(forType: .png))
    }

    func testAPlainBitmapIsReadAsPNG() throws {
        let owner = FakeOwner(), pixels = Data([255, 0, 0, 255, 0, 0, 0, 255])
        owner.offers[.bitmap] = try Array(XCTUnwrap(WindowsClipboardCodec.encodeDIB(width: 2, height: 1, premultipliedRGBA: pixels)))
        let board = WindowsPlatform(owner).pasteboard
        XCTAssertEqual(board.availableType(from: [.string, .png]), .png)
        XCTAssertEqual(board.data(forType: .png)?.prefix(8), Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
        owner.offers[.bitmap] = [1, 2, 3]
        XCTAssertNil(board.data(forType: .png))
    }

    func testFileItemsAndMixedPayload() throws {
        let board = WindowsPlatform(FakeOwner()).pasteboard
        let paths = [#"C:\folder\a #1"#, #"D:\東京\b"#, #"\\host\共享\two.txt"#, "\\\\host\\\u{0301}share\\\u{0308}e\u{0301}.txt"]
        let urls = try ["file:///C:/folder/a%20%231", "file:///D:/%E6%9D%B1%E4%BA%AC/b", "file:////host/%E5%85%B1%E4%BA%AB/two.txt", "file:////host/%CC%81share/%CC%88e%CC%81.txt"].map { try XCTUnwrap(URL(string: $0)) }
        XCTAssertTrue(board.writeFileURLs(urls))
        XCTAssertTrue(board.setString("caption", forType: .string))
        XCTAssertEqual(board.filePaths, paths)
        XCTAssertEqual(board.pasteboardItems.compactMap(\.fileURL), urls)
        XCTAssertEqual(board.string(forType: .fileURL), urls.first?.absoluteString)
        XCTAssertEqual(board.availableType(from: [.png, .fileNames, .string]), .fileNames)
        XCTAssertEqual(board.availableType(from: [.string, .fileURL]), .string)
        XCTAssertTrue(board.copy("clear"))
        XCTAssertNil(board.filePaths)
    }

    func testCopyImagePublishesPNGAndABitmapAndPreservesThemOnUpdate() throws {
        let owner = FakeOwner()
        let board = WindowsPlatform(owner).pasteboard
        XCTAssertTrue(board.setString("old", forType: .string))
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([0, 0, 0, 0, 255, 0, 0, 255]))))
        let bitmap = try XCTUnwrap(WindowsClipboardCodec.encodeDIB(width: 2, height: 1, premultipliedRGBA: Data([0, 0, 0, 0, 255, 0, 0, 255])))
        XCTAssertTrue(board.copyImage(image))
        let expected = try XCTUnwrap(board.data(forType: .png))
        XCTAssertEqual(expected.prefix(8), Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
        XCTAssertEqual(owner.offers[.bitmap], Array(bitmap))
        XCTAssertNil(board.string(forType: .string))
        let revision = board.changeCount
        XCTAssertTrue(board.setString("caption", forType: .string))
        XCTAssertEqual(board.changeCount, revision + 1)
        XCTAssertEqual(board.data(forType: .png), expected)
        XCTAssertEqual(owner.offers[.bitmap], Array(bitmap))
    }

    func testWriteSupportsFilesImagesAndMixedPayload() throws {
        let board = WindowsPlatform(FakeOwner()).pasteboard
        let url = try XCTUnwrap(URL(string: "file:///C:/folder/a"))
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([1, 2, 3, 255]))))
        XCTAssertTrue(board.write(fileURLs: [url], images: []))
        XCTAssertNil(board.data(forType: .png))
        XCTAssertEqual(board.filePaths, [#"C:\folder\a"#])
        XCTAssertTrue(board.write(fileURLs: [], images: [image]))
        XCTAssertNil(board.filePaths)
        XCTAssertNotNil(board.data(forType: .png))
        XCTAssertTrue(board.write(fileURLs: [url], images: [image]))
        XCTAssertTrue(board.setString("caption", forType: .string))
        XCTAssertEqual(board.filePaths, [#"C:\folder\a"#])
        XCTAssertNotNil(board.data(forType: .png))
        XCTAssertEqual(board.string(forType: .string), "caption")
    }

    func testAnUnreadablePictureLeavesTheClipboardAlone() throws {
        let board = WindowsPlatform(FakeOwner()).pasteboard
        XCTAssertTrue(board.writeFileURLs([try XCTUnwrap(URL(string: "file:///C:/folder/a"))]))
        let count = board.changeCount
        XCTAssertFalse(board.copyImage(PlatformImage(width: 1, height: 1, storage: UnreadableImage())))
        XCTAssertEqual(board.changeCount, count)
        XCTAssertEqual(board.filePaths, [#"C:\folder\a"#])
    }

    private final class UnreadableImage: PlatformImageStorage {
        func pixels() -> PlatformPixels? { nil }
    }
}
#endif
