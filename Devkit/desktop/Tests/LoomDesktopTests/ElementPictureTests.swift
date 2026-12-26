#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class ElementPictureTests: XCTestCase {
    private static let button = """
    ZStack(alignment: .topLeading) {
        Rect().fill("#ffff00").frame(width: 60, height: 60)
        Rect().fill("#0000ff").frame(width: 40, height: 40).margin(leading: 10, top: 10).id("blob")
        Rect().fill("#ff0000").frame(width: 10, height: 10).margin(leading: 25, top: 25).id("icon")
        Rect().fill("#00ff00").frame(width: 10, height: 10).margin(leading: 45, top: 45).id("lock")
    }.frame(width: 60, height: 60, alignment: .topLeading)
    """
    private var stage: DesktopStage?

    override func setUp() { DesktopStage.install() }

    override func tearDown() {
        Desktop.leaveStage()
        stage = nil
    }

    private func show(_ source: String, images: Set<String> = []) throws -> LoomView {
        let window = LoomViewWindow(size: CGSize(width: 60, height: 60))
        let white = try XCTUnwrap(LoomBitmap.image([UInt8](repeating: 255, count: 1600), width: 20, height: 20, bytesPerRow: 80, space: LoomRasterSpace.sRGB))
        var theme = LoomTheme.light
        theme.images = { images.contains($0) ? white : nil }
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: theme, localize: { $0 }), frame: window.root.bounds, trust: .app)
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Picture")
        stage?.show()
        draw()
        return view
    }

    private func draw() {
        guard let stage else { return }
        let size = stage.window.root.frame.size
        frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
    }

    private func colors(_ image: LoomPixelImage?, _ points: [(x: Int, y: Int)]) throws -> [String] {
        let image = try XCTUnwrap(image)
        let names: [[UInt8]: String] = [[0, 255, 255, 255]: "yellow", [0, 255, 0, 255]: "green", [0, 0, 255, 255]: "red", [255, 0, 0, 255]: "blue", [0, 0, 0, 0]: "clear"]
        return points.map { x, y in
            let pixel = Array(image.pixels[(y * image.bytesPerRow + x * 4)...].prefix(4))
            return names[pixel] ?? "\(pixel)"
        }
    }

    func testThePictureOfAnElementShowsWhatIsSeenInItsPlace() throws {
        let view = try show(Self.button), picture = try XCTUnwrap(view.snapshot(id: "blob"))
        XCTAssertEqual([picture.width, picture.height], [40, 40])
        XCTAssertEqual(try colors(picture, [(2, 2), (20, 20), (37, 37)]), ["blue", "red", "green"])
        view.setInteractionHidden(true, id: "lock")
        XCTAssertEqual(try colors(view.snapshot(id: "blob"), [(2, 2), (20, 20), (37, 37)]), ["blue", "red", "blue"])
    }

    func testThePictureLeavesOutAProtectedLayerButKeepsItsNeighbors() throws {
        let view = try show(Self.button.replacingOccurrences(of: ".id(\"lock\")", with: ".preventsCapture().id(\"lock\")"))
        XCTAssertNil(view.snapshot(id: "lock"))
        XCTAssertEqual(try colors(view.snapshot(id: "blob"), [(20, 20), (37, 37)]), ["red", "blue"])
        XCTAssertEqual(try colors(view.snapshot(id: "icon"), [(5, 5)]), ["red"])
    }

    func testAProtectedNeighborMayTouchTheEdgeOfThePicture() throws {
        let view = try show("""
        HStack(spacing: 0) {
            Rect().fill("#0000ff").frame(width: 30, height: 60).id("left")
            Rect().fill("#ff0000").frame(width: 30, height: 60).preventsCapture()
        }
        """)
        XCTAssertEqual(try colors(view.snapshot(id: "left"), [(0, 0), (29, 59)]), ["blue", "blue"])
        XCTAssertNil(view.snapshotImage(scale: 1))
    }

    func testAProtectedNeighborInAPresentationDoesNotStopThePicture() throws {
        let view = try show(Self.button.replacingOccurrences(of: ".id(\"lock\")", with: ".preventsCapture().id(\"lock\")") + ".id(\"page\")")
        let page = try XCTUnwrap(view.superview), host = LoomPresentationHost(frame: page.bounds)
        page.addSubview(host)
        view.setPresentationHosts([(try XCTUnwrap(view.element(id: "page")), host)])
        draw()
        XCTAssertEqual(try colors(view.snapshot(id: "blob"), [(2, 2), (20, 20), (37, 37)]), ["blue", "red", "blue"])
        XCTAssertNil(view.snapshot(id: "lock"))
    }

    func testATintedImageIsInItsPictureAsItIsShown() throws {
        let view = try show("ZStack { Image(\"icon\").tint(\"#00ff00\").frame(width: 20, height: 20).id(\"icon\") }", images: ["icon"])
        XCTAssertEqual(try colors(view.snapshot(id: "icon"), [(10, 10)]), ["green"])
    }

    func testAHiddenElementIsInItsPictureAndStaysHidden() throws {
        let view = try show(Self.button)
        view.setInteractionHidden(true, id: "blob")
        draw()
        XCTAssertEqual(try colors(view.snapshot(id: "blob"), [(2, 2), (20, 20)]), ["blue", "red"])
        XCTAssertEqual(try colors(view.snapshotImage(scale: 1), [(12, 12), (30, 30)]), ["yellow", "red"])
        view.setInteractionHidden(false, id: "blob")
        XCTAssertEqual(try colors(view.snapshotImage(scale: 1), [(12, 12), (30, 30)]), ["blue", "red"])
    }
}
#endif
