import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class ElementLookupTests: XCTestCase {
    func testFindElementReturnsFirstDescendantWithMatchingID() throws {
        let document = try LoomCompiler.compile("""
        VStack {
            Rect().id("seg")
            HStack {
                Rect().id("other")
                Rect().id("seg")
            }
        }
        """)
        let runtime = LoomRuntime(document: document)
        let found = LoomElementLookup.findElement(in: runtime.root, id: "seg")
        XCTAssertNotNil(found)
        XCTAssertEqual(found?.style.id, "seg")
        XCTAssertNil(LoomElementLookup.findElement(in: runtime.root, id: "missing"))
        let other = LoomElementLookup.findElement(in: runtime.root, id: "other")
        XCTAssertEqual(other?.style.id, "other")
    }
}
