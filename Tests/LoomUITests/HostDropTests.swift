import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class HostDropTests: XCTestCase {
    private static let folderType = NSPasteboard.PasteboardType("org.loom.tests.folder")

    private final class Target: LoomHostDropTarget {
        var dropTypes: [NSPasteboard.PasteboardType] { [HostDropTests.folderType] }
        func update(_ sender: NSDraggingInfo) -> NSDragOperation { .move }
        func perform(_ sender: NSDraggingInfo) -> Bool { true }
        func exit() {}
    }

    private func mount() throws -> LoomView {
        _ = NSApplication.shared
        return try rendered("VStack { Text(\"Folders\") }", width: 200, height: 40, trust: .app, encoded: true)
    }

    private func board(_ type: NSPasteboard.PasteboardType) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("org.loom.tests.drop." + UUID().uuidString))
        board.declareTypes([type], owner: nil)
        board.setString("1", forType: type)
        return board
    }

    func testHostTargetRegistersAndTakesDragsOfItsTypes() throws {
        let view = try mount()
        let target = Target()
        XCTAssertNil(view.hostDropTarget(for: board(Self.folderType)))
        view.hostDrop = target
        XCTAssertTrue(view.registeredDraggedTypes.contains(Self.folderType))
        let folder = board(Self.folderType)
        let text = board(.string)
        XCTAssertTrue(view.hostDropTarget(for: folder) === target)
        XCTAssertNil(view.hostDropTarget(for: text))
        folder.releaseGlobally()
        text.releaseGlobally()
    }

    func testTheViewDoesNotKeepItsHostTarget() throws {
        let view = try mount()
        var target: Target? = Target()
        view.hostDrop = target
        weak var released = target
        target = nil
        XCTAssertNil(released)
        XCTAssertNil(view.hostDrop)
    }
}
