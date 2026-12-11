import Foundation
import XCTest
import LoomCompiler
import LoomGeometry
import LoomWindows
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class BackdropTests: PixelTestCase {
    private let white = LoomCoreColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    private func glass(_ filter: LoomBackdropFilter = LoomBackdropFilter(radius: 20), _ color: LoomCoreColor? = nil) -> LoomCoreLayer {
        let glass = layer(CGRect(x: 40, y: 40, width: 120, height: 120), color)
        glass.backgroundFilters = [filter]
        return glass
    }

    private var halves: LoomCoreLayer { layer(CGRect(x: 0, y: 0, width: 100, height: 200), white) }

    func testWhatIsBehindIsBlurredInsideTheBounds() throws {
        let image = try render { root in
            root.addSublayer(halves)
            root.addSublayer(glass())
        }
        XCTAssertEqual(image.red(90, 20), 255)
        XCTAssertEqual(image.red(110, 20), 0)
        XCTAssertEqual(image.red(80, 100), 214, accuracy: 25)
        XCTAssertEqual(image.red(120, 100), 41, accuracy: 25)
    }

    func testTheBackgroundAndSublayersDrawOverTheBlur() throws {
        let image = try render { root in
            root.addSublayer(layer(CGRect(x: 0, y: 0, width: 200, height: 200), white))
            let glass = glass(LoomBackdropFilter(radius: 5), LoomCoreColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.5))
            glass.addSublayer(layer(CGRect(x: 10, y: 10, width: 20, height: 20), green))
            root.addSublayer(glass)
        }
        XCTAssertEqual(image.red(120, 120), 128, accuracy: 4)
        XCTAssertEqual(image.name(60, 60), "G")
        XCTAssertEqual(image.red(20, 20), 255)
    }

    func testColoursAreChanged() throws {
        let image = try render { root in
            root.addSublayer(layer(CGRect(x: 0, y: 0, width: 200, height: 100), red))
            root.addSublayer(glass(LoomBackdropFilter(radius: 0, saturation: 0, brightness: 0.2)))
        }
        XCTAssertEqual(image.red(100, 60), 105, accuracy: 6)
        XCTAssertEqual(image.blue(100, 60), 105, accuracy: 6)
        XCTAssertEqual(image.red(100, 140), 51, accuracy: 6)
        XCTAssertEqual(image.name(100, 20), "R")
    }

    func testRoundCornersClipTheBlur() throws {
        let filter = LoomBackdropFilter(radius: 0, brightness: 1)
        for masks in [false, true] {
            let image = try render { root in
                let glass = glass(filter)
                glass.cornerRadius = 40
                glass.masksToBounds = masks
                root.addSublayer(glass)
            }
            XCTAssertEqual(image.red(43, 43), 0)
            XCTAssertEqual(image.red(156, 156), 0)
            XCTAssertGreaterThan(image.red(100, 42), 250)
        }
    }

    func testAClippingParentClipsTheBlur() throws {
        let image = try render { root in
            let parent = layer(CGRect(x: 20, y: 20, width: 100, height: 100))
            parent.cornerRadius = 50
            parent.masksToBounds = true
            let glass = layer(CGRect(x: 0, y: 0, width: 150, height: 150))
            glass.backgroundFilters = [LoomBackdropFilter(radius: 0, brightness: 1)]
            parent.addSublayer(glass)
            root.addSublayer(parent)
        }
        XCTAssertEqual(image.red(23, 23), 0)
        XCTAssertGreaterThan(image.red(70, 70), 250)
        XCTAssertEqual(image.red(130, 70), 0)
    }

    func testAFadedParentFadesTheBlur() throws {
        let image = try render { root in
            root.addSublayer(halves)
            let parent = layer(CGRect(x: 0, y: 0, width: 200, height: 200))
            parent.opacity = 0.5
            parent.addSublayer(glass())
            root.addSublayer(parent)
        }
        XCTAssertEqual(image.red(120, 100), 20, accuracy: 14)
        XCTAssertEqual(image.red(80, 100), 234, accuracy: 14)
    }

    func testALayerWithAShadowStillBlurs() throws {
        let image = try render { root in
            root.addSublayer(halves)
            let glass = glass()
            glass.shadowOpacity = 1
            glass.shadowColor = green
            glass.shadowRadius = 0
            glass.shadowOffset = .zero
            glass.shadowPath = LoomPath(rect: CGRect(x: 0, y: -30, width: 120, height: 10), transform: nil)
            root.addSublayer(glass)
        }
        XCTAssertEqual(image.name(60, 15), "G")
        XCTAssertGreaterThan(image.red(105, 100), 60)
    }

    func testTheBlurCanComeLaterAndGoAway() throws {
        for radius in [CGFloat(0), 30] {
            let make: (LoomCoreLayer) -> LoomCoreLayer = { root in
                root.addSublayer(self.halves)
                let glass = self.layer(CGRect(x: 40, y: 40, width: 120, height: 120), LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 0.5))
                glass.cornerRadius = radius
                root.addSublayer(glass)
                return glass
            }
            let plain = try render { _ = make($0) }
            let blurred = try render { make($0).backgroundFilters = [LoomBackdropFilter(radius: 20)] }
            var glass: LoomCoreLayer!
            let later = try render { glass = make($0) } then: { _ in glass.backgroundFilters = [LoomBackdropFilter(radius: 20)] }
            let gone = try render { glass = make($0); glass.backgroundFilters = [LoomBackdropFilter(radius: 20)] } then: { _ in glass.backgroundFilters = nil }
            XCTAssertEqual(later.pixels, blurred.pixels)
            XCTAssertEqual(gone.pixels, plain.pixels)
            XCTAssertNotEqual(plain.pixels, blurred.pixels)
        }
    }

    private var windows: [LoomHostWindow] = []

    override func tearDown() {
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    private func page(_ source: String) throws -> (_ x: CGFloat, _ y: CGFloat) -> UInt32 {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        let document = try LoomCompiler.compile(source, trust: .app)
        window.contentView = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: 60)
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        return { x, y in
            let index = Int((y * scale).rounded()) * width + Int((x * scale).rounded())
            return pixels.indices.contains(index) ? pixels[index] & 0xFFFFFF : 0xDEAD00
        }
    }

    private func over(_ top: String) throws -> (_ x: CGFloat, _ y: CGFloat) -> UInt32 {
        try page("""
        ZStack {
            HStack(spacing: 0) {
                VStack { }.frame(width: 150, height: 200).background("#FFFFFF")
                VStack { }.frame(width: 150, height: 200).background("#000000")
            }
            \(top)
        }
        .frame(width: 300, height: 200)
        """)
    }

    private func grey(_ pixel: UInt32) -> Int { Int(pixel & 0xFF) }

    func testABackdropOnAPageBlurs() throws {
        for (name, look) in [("plain", "backdrop(blur: 20)"), ("window", "backdrop(material: \"window\", tint: \"clear\")"), ("menu", "backdrop(material: \"menu\", appearance: \"light\")"), ("glass", "glass(radius: 16)")] {
            let at = try over("VStack { }.frame(width: 200, height: 100).\(look)")
            XCTAssertEqual(at(140, 20), 0xFFFFFF, name)
            XCTAssertEqual(at(160, 20), 0x000000, name)
            XCTAssertLessThan(grey(at(152, 100)), 252, name)
            XCTAssertGreaterThan(grey(at(152, 100)), 60, name)
            XCTAssertLessThan(grey(at(148, 100)) - grey(at(152, 100)), 40, name)
        }
    }

    func testTextOnGlassIsSeen() throws {
        for look in ["glass(radius: 8, tint: \"#FFFFFF\")", "backdrop(material: \"menu\", appearance: \"light\")"] {
            let at = try over("Text(\"____\").font(size: 40).foreground(\"#FF0000\").padding(20).\(look)")
            var seen = false
            for y in stride(from: CGFloat(80), to: 150, by: 1) {
                let pixel = at(140, y)
                if pixel >> 16 > 200, pixel & 0xFF < 80 { seen = true }
            }
            XCTAssertTrue(seen, look)
        }
    }

    func testABackdropCanLookBehindTheWindowAndBack() throws {
        func glass(_ root: LoomCoreLayer, _ filter: LoomBackdropFilter) -> LoomCoreLayer {
            root.addSublayer(layer(CGRect(x: 0, y: 0, width: 100, height: 200), red))
            let glass = layer(CGRect(x: 40, y: 40, width: 120, height: 120))
            glass.cornerRadius = 20
            glass.masksToBounds = true
            glass.backgroundFilters = [filter]
            root.addSublayer(glass)
            return glass
        }
        let inside = LoomBackdropFilter(radius: 10)
        let behind = LoomBackdropFilter(radius: 10, behindWindow: true)
        XCTAssertNotEqual(inside, behind)
        let plain = try render { _ = glass($0, inside) }
        var shown: LoomCoreLayer!
        let image = try render { shown = glass($0, behind) } then: { _ in shown.backgroundFilters = [inside] }
        XCTAssertEqual(image.pixels, plain.pixels)
    }
}
