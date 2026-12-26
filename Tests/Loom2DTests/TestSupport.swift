import Loom2D
import XCTest

class Loom2DTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom2D.install()
    }
}
