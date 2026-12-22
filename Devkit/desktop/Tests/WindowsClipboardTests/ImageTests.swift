import Foundation
import XCTest
@testable import WindowsClipboard
#if os(Windows)
import WinSDK
#endif

private final class RejectingService: IsolatedImageService {
    var received: Data?

    func decodePNG(_ bytes: Data) throws -> Int {
        received = bytes
        throw CocoaError(.fileReadCorruptFile)
    }
}

final class ImageTests: XCTestCase {
    private func fixture() throws -> Data {
        let devkit = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        return try Data(contentsOf: devkit.appendingPathComponent("media/fixtures/sample.png"))
    }

    func testOpaqueTransferWithoutLocalDecode() throws {
        let owner = FakeOwner()
        let board = Clipboard(owner)
        let sample = try fixture()
        XCTAssertTrue(board.copyPNG(sample))
        XCTAssertEqual(board.png, sample)
        let reads = owner.reads
        XCTAssertNil(board.image(using: nil as RejectingService?))
        XCTAssertEqual(owner.reads, reads)
        let service = RejectingService()
        let corrupt = Data([0xff, 0x00, 0xab])
        owner.offers[.png] = Array(corrupt)
        XCTAssertNil(board.image(using: service))
        XCTAssertEqual(service.received, corrupt)
        XCTAssertEqual(board.png, corrupt)
        XCTAssertFalse(board.copyPNG(Data()))
        XCTAssertFalse(board.copyPNG(Data(count: Format.png.limit + 1)))
        XCTAssertEqual(board.png, corrupt)
        let before = owner.reads
        owner.reportedSize = Format.png.limit + 1
        XCTAssertNil(board.image(using: service))
        XCTAssertNil(board.png)
        XCTAssertEqual(owner.reads, before)
    }

    #if os(Windows)
    func testNativeHandlesAndBytes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_CLIPBOARD_SMOKE"] == "1")
        let board = Clipboard(NativeOwner())
        let sample = try fixture()
        let paths = [#"C:\Documents\one.txt"#, #"C:\Documents\🚀 two.doc"#]
        let offers: [Format: [UInt8]] = [
            .png: Array(sample),
            .files: try XCTUnwrap(WindowsFormat.drop(paths)),
            .text: try XCTUnwrap(WindowsFormat.text("⭐️"))
        ]
        func cycle() throws {
            XCTAssertTrue(board.replace(offers))
            XCTAssertEqual(board.png, sample)
            XCTAssertEqual(board.paths, paths)
            XCTAssertEqual(board.text, "⭐️")
            XCTAssertTrue(board.replace([:]))
        }
        func handles() -> [DWORD] {
            var count: DWORD = 0
            XCTAssertTrue(GetProcessHandleCount(GetCurrentProcess(), &count))
            return [count, GetGuiResources(GetCurrentProcess(), DWORD(GR_USEROBJECTS)), GetGuiResources(GetCurrentProcess(), DWORD(GR_GDIOBJECTS))]
        }
        for _ in 0..<5 { try cycle() }
        let before = handles()
        for _ in 0..<100 { try cycle() }
        let after = handles()
        print("PNG \(sample.count) bytes, 100 cycles, kernel/user/GDI \(before) -> \(after)")
        XCTAssertLessThanOrEqual(after[0], before[0])
        XCTAssertEqual(after.dropFirst(), before.dropFirst())
    }
    #endif
}
