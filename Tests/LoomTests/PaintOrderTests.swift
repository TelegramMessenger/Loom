import LoomCompiler
import LoomCore
import XCTest

final class PaintOrderTests: XCTestCase {
    func testRaisedChildrenAreFoundThroughBlocksButNotThroughViews() throws {
        let source = """
        state direct = 0
        state nested = 0
        ZStack {
            Rect().zIndex(direct)
            if true { for item in [1] key item { Rect().zIndex(nested) } }
        }
        """
        XCTAssertFalse(try root(source).raisesChildren)
        XCTAssertTrue(try root(source, ["direct": .double(1)]).raisesChildren)
        XCTAssertTrue(try root(source, ["nested": .double(-1)]).raisesChildren)
        XCTAssertFalse(try root("ZStack { ZStack { Rect().zIndex(1) } }").raisesChildren)
    }

    func testAnElementKnowsWhetherItHasChildren() throws {
        XCTAssertTrue(try root("VStack { Rect() }").hasChildren)
        XCTAssertFalse(try root("Rect()").hasChildren)
    }
}
