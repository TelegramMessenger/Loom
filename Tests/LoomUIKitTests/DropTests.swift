#if os(iOS)
import LoomPlatform
import UniformTypeIdentifiers
import XCTest
@testable import LoomCore
@testable import LoomUI

final class DropTests: XCTestCase {
    private final class ScriptedDropSession: NSObject, UIDropSession {
        let items: [UIDragItem]
        var point: CGPoint
        var progressIndicatorStyle = UIDropSessionProgressIndicatorStyle.none
        let progress = Progress()

        init(_ providers: [NSItemProvider], at point: CGPoint) {
            items = providers.map(UIDragItem.init(itemProvider:))
            self.point = point
        }

        var localDragSession: UIDragSession? { nil }
        var allowsMoveOperation: Bool { false }
        var isRestrictedToDraggingApplication: Bool { false }

        func location(in view: UIView) -> CGPoint { point }

        func hasItemsConforming(toTypeIdentifiers typeIdentifiers: [String]) -> Bool {
            items.contains { item in typeIdentifiers.contains { item.itemProvider.hasItemConformingToTypeIdentifier($0) } }
        }

        func canLoadObjects(ofClass aClass: NSItemProviderReading.Type) -> Bool {
            items.contains { $0.itemProvider.canLoadObject(ofClass: aClass) }
        }

        func loadObjects(ofClass aClass: NSItemProviderReading.Type, completion: @escaping ([NSItemProviderReading]) -> Void) -> Progress {
            completion([])
            return progress
        }
    }

    private static let board = """
    state over = false
    state hoverFiles = []
    state hoverText = ""
    state hoverKinds = []
    state gotFiles = []
    state gotText = ""
    state gotKinds = []
    state drops = 0
    VStack(spacing: 0) {
        Rect().frame(width: 300, height: 200).background("#eeeeee").onDropHover { over = hovering; hoverFiles = files; hoverText = text; hoverKinds = kinds }.onDrop { gotFiles = files; gotText = text; gotKinds = kinds; drops += 1 }.id("target")
        Rect().frame(width: 300, height: 100).background("#000000").id("outside")
    }
    """

    private var cleanup: [URL] = []

    override func tearDown() {
        for url in cleanup { try? FileManager.default.removeItem(at: url) }
        super.tearDown()
    }

    private func center(_ host: LoomHost, _ id: String) throws -> CGPoint {
        let frame = try host.frame(of: id)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func value(_ host: LoomHost, _ name: String) -> Value? {
        host.view.runtime.value(of: name)
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func pdf() throws -> (URL, Data) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        cleanup.append(folder)
        let url = folder.appendingPathComponent("report.pdf")
        let bytes = Data("%PDF-1.4 loom".utf8)
        try bytes.write(to: url)
        return (url, bytes)
    }

    func testTheViewRegistersADropInteraction() throws {
        let host = try LoomHost(Self.board)
        XCTAssertTrue(host.view.interactions.contains { $0 is UIDropInteraction })
        let plain = try LoomHost("Rect().frame(width: 10, height: 10)")
        XCTAssertFalse(plain.view.interactions.contains { $0 is UIDropInteraction })
    }

    func testTheSharedSessionTargetsAndDeliversToTheDocument() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let session = LoomDropSession(kinds: DropKinds.files | DropKinds.text, files: ["/tmp/a.txt"], text: "hello", pasteboard: "")
        host.view.beginDropSession(session)
        XCTAssertTrue(host.view.dropAccepted(at: try center(host, "target")))
        XCTAssertEqual(value(host, "over"), .bool(true))
        XCTAssertEqual(value(host, "hoverKinds"), .list([.string("files"), .string("text")]))
        XCTAssertFalse(host.view.dropAccepted(at: try center(host, "outside")))
        XCTAssertEqual(value(host, "over"), .bool(false))
        XCTAssertTrue(host.view.dropAccepted(at: try center(host, "target")))
        let target = try XCTUnwrap(host.view.dropTarget(session, at: try center(host, "target")))
        XCTAssertEqual(target.style.id, "target")
        XCTAssertNil(host.view.dropTarget(session, at: try center(host, "outside")))
        host.view.drop(session, on: target)
        host.view.endDropSession()
        host.view.updateNow()
        XCTAssertEqual(value(host, "gotFiles"), .list([.string("/tmp/a.txt")]))
        XCTAssertEqual(value(host, "gotText"), .string("hello"))
        XCTAssertEqual(value(host, "gotKinds"), .list([.string("files"), .string("text")]))
        XCTAssertEqual(value(host, "over"), .bool(false))
    }

    func testADroppedTextReachesTheDocument() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let session = ScriptedDropSession([NSItemProvider(object: "hello from a drag" as NSString)], at: try center(host, "target"))
        let interaction = try XCTUnwrap(host.view.interactions.compactMap { $0 as? UIDropInteraction }.first)
        XCTAssertTrue(host.view.dropInteraction(interaction, canHandle: session))
        host.view.dropInteraction(interaction, sessionDidEnter: session)
        XCTAssertEqual(host.view.dropInteraction(interaction, sessionDidUpdate: session).operation, .copy)
        XCTAssertEqual(value(host, "over"), .bool(true))
        XCTAssertEqual(value(host, "hoverKinds"), .list([.string("text")]))
        XCTAssertEqual(value(host, "hoverText"), .string(""))
        session.point = try center(host, "outside")
        XCTAssertEqual(host.view.dropInteraction(interaction, sessionDidUpdate: session).operation, .cancel)
        XCTAssertEqual(value(host, "over"), .bool(false))
        session.point = try center(host, "target")
        XCTAssertEqual(host.view.dropInteraction(interaction, sessionDidUpdate: session).operation, .copy)
        host.view.dropInteraction(interaction, performDrop: session)
        waitUntil { self.value(host, "drops")?.asInt == 1 }
        host.view.updateNow()
        XCTAssertEqual(value(host, "gotText"), .string("hello from a drag"))
        XCTAssertEqual(value(host, "gotFiles"), .list([]))
        XCTAssertEqual(value(host, "gotKinds"), .list([.string("text")]))
        XCTAssertEqual(value(host, "over"), .bool(false))
        host.view.dropInteraction(interaction, sessionDidEnd: session)
        XCTAssertEqual(value(host, "drops")?.asInt, 1)
    }

    func testADroppedFileIsCopiedForTheDocument() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let (url, bytes) = try pdf()
        let session = ScriptedDropSession([try XCTUnwrap(NSItemProvider(contentsOf: url))], at: try center(host, "target"))
        let interaction = try XCTUnwrap(host.view.interactions.compactMap { $0 as? UIDropInteraction }.first)
        XCTAssertTrue(host.view.dropInteraction(interaction, canHandle: session))
        host.view.dropInteraction(interaction, sessionDidEnter: session)
        XCTAssertEqual(host.view.dropInteraction(interaction, sessionDidUpdate: session).operation, .copy)
        XCTAssertEqual(value(host, "hoverKinds")?.asList?.first, .string("files"))
        XCTAssertEqual(value(host, "hoverFiles"), .list([]))
        host.view.dropInteraction(interaction, performDrop: session)
        waitUntil { self.value(host, "drops")?.asInt == 1 }
        host.view.updateNow()
        let files = try XCTUnwrap(value(host, "gotFiles")?.asList?.compactMap(\.asString))
        XCTAssertEqual(files.count, 1)
        let dropped = URL(fileURLWithPath: try XCTUnwrap(files.first))
        cleanup.append(dropped.deletingLastPathComponent())
        XCTAssertNotEqual(dropped, url)
        XCTAssertEqual(dropped.pathExtension, "pdf")
        XCTAssertEqual(try Data(contentsOf: dropped), bytes)
        XCTAssertEqual(value(host, "over"), .bool(false))
    }

    private func dropped(_ host: LoomHost, _ providers: [NSItemProvider]) throws -> (interaction: UIDropInteraction, session: ScriptedDropSession) {
        let session = ScriptedDropSession(providers, at: try center(host, "target"))
        let interaction = try XCTUnwrap(host.view.interactions.compactMap { $0 as? UIDropInteraction }.first)
        XCTAssertTrue(host.view.dropInteraction(interaction, canHandle: session))
        host.view.dropInteraction(interaction, sessionDidEnter: session)
        XCTAssertEqual(host.view.dropInteraction(interaction, sessionDidUpdate: session).operation, .copy)
        host.view.dropInteraction(interaction, performDrop: session)
        return (interaction, session)
    }

    private func droppedFile(_ host: LoomHost) throws -> URL {
        let count = value(host, "drops")?.asInt ?? 0
        let (url, _) = try pdf()
        _ = try dropped(host, [try XCTUnwrap(NSItemProvider(contentsOf: url))])
        waitUntil { self.value(host, "drops")?.asInt == count + 1 }
        host.view.updateNow()
        let file = URL(fileURLWithPath: try XCTUnwrap(value(host, "gotFiles")?.asList?.first?.asString))
        cleanup.append(file.deletingLastPathComponent())
        return file
    }

    func testStyledTextArrivesAsText() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let styled = NSAttributedString(string: "styled words", attributes: [.font: UIFont.boldSystemFont(ofSize: 14)])
        _ = try dropped(host, [NSItemProvider(object: styled)])
        XCTAssertEqual(value(host, "hoverKinds"), .list([.string("text")]))
        waitUntil { self.value(host, "drops")?.asInt == 1 }
        host.view.updateNow()
        XCTAssertEqual(value(host, "gotText"), .string("styled words"))
        XCTAssertEqual(value(host, "gotFiles"), .list([]))
        XCTAssertEqual(value(host, "gotKinds"), .list([.string("text")]))
    }

    func testAWebArchiveWithTextArrivesAsText() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.webArchive.identifier, visibility: .all) { load in
            load(Data("<html>archived page</html>".utf8), nil)
            return nil
        }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { load in
            load(Data("archived page".utf8), nil)
            return nil
        }
        _ = try dropped(host, [provider])
        XCTAssertEqual(value(host, "hoverKinds"), .list([.string("text")]))
        waitUntil { self.value(host, "drops")?.asInt == 1 }
        host.view.updateNow()
        XCTAssertEqual(value(host, "gotText"), .string("archived page"))
        XCTAssertEqual(value(host, "gotFiles"), .list([]))
    }

    func testDataWithoutTextArrivesAsAFile() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { load in
            load(Data([0x89, 0x50, 0x4E, 0x47]), nil)
            return nil
        }
        provider.registerObject(URL(string: "https://example.com/picture.png")! as NSURL, visibility: .all)
        _ = try dropped(host, [provider])
        XCTAssertEqual(value(host, "hoverKinds")?.asList?.first, .string("files"))
        waitUntil { self.value(host, "drops")?.asInt == 1 }
        host.view.updateNow()
        let files = try XCTUnwrap(value(host, "gotFiles")?.asList?.compactMap(\.asString))
        XCTAssertEqual(files.count, 1)
        cleanup.append(contentsOf: files.map { URL(fileURLWithPath: $0).deletingLastPathComponent() })
        XCTAssertEqual(URL(fileURLWithPath: try XCTUnwrap(files.first)).pathExtension, "png")
    }

    func testDroppedFilesLastUntilTheNextDropIsDelivered() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let first = try autoreleasepool { try droppedFile(host) }
        let interaction = try XCTUnwrap(host.view.interactions.compactMap { $0 as? UIDropInteraction }.first)
        let passing = ScriptedDropSession([NSItemProvider(object: "passing" as NSString)], at: try center(host, "target"))
        host.view.dropInteraction(interaction, sessionDidEnter: passing)
        host.view.dropInteraction(interaction, sessionDidExit: passing)
        host.view.dropInteraction(interaction, sessionDidEnd: passing)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        host.view.removeFromSuperview()
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        host.window.addSubview(host.view)
        try autoreleasepool {
            let (url, _) = try pdf()
            _ = try dropped(host, [try XCTUnwrap(NSItemProvider(contentsOf: url))])
            XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
            waitUntil { self.value(host, "drops")?.asInt == 2 }
        }
        host.view.updateNow()
        let second = try XCTUnwrap(value(host, "gotFiles")?.asList?.first?.asString)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
    }

    func testDroppedFilesAreRemovedWithTheView() throws {
        var file: URL?
        weak var released: LoomView?
        try autoreleasepool {
            let host = try LoomHost(Self.board, trust: .app)
            file = try droppedFile(host)
            released = host.view
            host.view.removeFromSuperview()
        }
        XCTAssertNil(released)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(file).path))
    }

    func testADropOutsideEveryTargetDeliversNothing() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let session = ScriptedDropSession([NSItemProvider(object: "stray" as NSString)], at: try center(host, "target"))
        let interaction = try XCTUnwrap(host.view.interactions.compactMap { $0 as? UIDropInteraction }.first)
        host.view.dropInteraction(interaction, sessionDidEnter: session)
        _ = host.view.dropInteraction(interaction, sessionDidUpdate: session)
        session.point = try center(host, "outside")
        host.view.dropInteraction(interaction, performDrop: session)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(value(host, "drops")?.asInt, 0)
        XCTAssertEqual(value(host, "over"), .bool(false))
        XCTAssertNil(host.view.dropSession)
    }

    func testADragWithNothingTheDocumentTakesIsRefused() throws {
        let host = try LoomHost(Self.board, trust: .app)
        let interaction = try XCTUnwrap(host.view.interactions.compactMap { $0 as? UIDropInteraction }.first)
        let empty = ScriptedDropSession([], at: try center(host, "target"))
        XCTAssertFalse(host.view.dropInteraction(interaction, canHandle: empty))
    }
}
#endif
