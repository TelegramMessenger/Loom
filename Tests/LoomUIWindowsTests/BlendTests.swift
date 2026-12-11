import Foundation
import XCTest
import LoomCompiler
import LoomGeometry
import LoomWindows
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class BlendTests: PixelTestCase {
    private typealias RGB = [Double]
    private let below: RGB = [0.8, 0.4, 0.2]
    private let above: RGB = [0.4, 0.6, 0.9]

    private func color(_ c: RGB, _ alpha: CGFloat = 1) -> LoomCoreColor {
        LoomCoreColor(srgbRed: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: alpha)
    }

    private func scene(_ root: LoomCoreLayer, _ blend: String?, _ configure: (LoomCoreLayer) -> Void = { _ in }) {
        root.addSublayer(layer(CGRect(x: 0, y: 0, width: 100, height: 200), color(below)))
        let top = layer(CGRect(x: 40, y: 40, width: 120, height: 120), color(above))
        top.compositingFilter = blend
        configure(top)
        root.addSublayer(top)
    }

    private func assert(_ image: Image, _ x: Int, _ y: Int, _ expected: RGB, _ name: String, accuracy: Int = 4, file: StaticString = #filePath, line: UInt = #line) {
        let shown = [image.red(x, y), image.green(x, y), image.blue(x, y)]
        for (value, wanted) in zip(shown, expected) {
            guard abs(value - Int((wanted * 255).rounded())) > accuracy else { continue }
            XCTFail("\(name): \(shown) against \(expected.map { Int(($0 * 255).rounded()) })", file: file, line: line)
            return
        }
    }

    private func lum(_ c: RGB) -> Double { 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2] }

    private func sat(_ c: RGB) -> Double { c.max()! - c.min()! }

    private func clip(_ c: RGB) -> RGB {
        let l = lum(c), n = c.min()!, x = c.max()!
        var c = c
        if n < 0 { c = c.map { l + ($0 - l) * l / (l - n) } }
        if x > 1 { c = c.map { l + ($0 - l) * (1 - l) / (x - l) } }
        return c
    }

    private func set(lum l: Double, _ c: RGB) -> RGB { clip(c.map { $0 + l - lum(c) }) }

    private func set(sat s: Double, _ c: RGB) -> RGB {
        let n = c.min()!, spread = sat(c)
        return c.map { spread == 0 ? 0 : ($0 - n) * s / spread }
    }

    func testEveryModeBlendsWithWhatIsBehind() throws {
        let separable: [(String, (Double, Double) -> Double)] = [
            ("multiply", { b, s in b * s }),
            ("screen", { b, s in b + s - b * s }),
            ("overlay", { b, s in b <= 0.5 ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s) }),
            ("hardLight", { b, s in s <= 0.5 ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s) }),
            ("darken", { b, s in min(b, s) }),
            ("lighten", { b, s in max(b, s) }),
            ("colorDodge", { b, s in min(b / (1 - s), 1) }),
            ("colorBurn", { b, s in 1 - min((1 - b) / s, 1) }),
            ("difference", { b, s in abs(b - s) }),
            ("exclusion", { b, s in b + s - 2 * b * s }),
            ("linearBurn", { b, s in max(b + s - 1, 0) }),
            ("linearDodge", { b, s in min(b + s, 1) }),
            ("subtract", { b, s in max(b - s, 0) }),
            ("divide", { b, s in min(b / s, 1) }),
            ("softLight", { b, s in
                if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
                let d = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
                return b + (2 * s - 1) * (d - b)
            }),
        ]
        var wanted = separable.map { name, blend in (name, zip(below, above).map { blend($0, $1) }) }
        wanted.append(("hue", set(lum: lum(below), set(sat: sat(below), above))))
        wanted.append(("saturation", set(lum: lum(below), set(sat: sat(above), below))))
        wanted.append(("color", set(lum: lum(below), above)))
        wanted.append(("luminosity", set(lum: lum(above), below)))
        wanted.append(contentsOf: ["sourceAtop", "sourceIn", "sourceOver"].map { ($0, above) })
        XCTAssertEqual(Set(wanted.map(\.0)).union(["sourceOut"]), LoomSurfaceValues.blendModes)
        for (name, expected) in wanted {
            let filter = try XCTUnwrap(LoomSurfaceValues.blendFilter(name) as? String)
            XCTAssertEqual(LoomBlend(filter) == nil, name == "sourceOver", name)
            let image = try render { scene($0, filter) }
            assert(image, 70, 100, expected, name, accuracy: name == "softLight" ? 8 : 4)
            assert(image, 20, 100, below, name)
        }
        XCTAssertNil(LoomSurfaceValues.blendFilter("nonsense"))
    }

    func testOpacityAndClearPartsShowWhatIsBehind() throws {
        let image = try render { root in
            scene(root, "multiplyBlendMode") {
                $0.opacity = 0.5
                $0.cornerRadius = 30
            }
        }
        assert(image, 70, 100, zip(below, above).map { ($0 + $0 * $1) / 2 }, "half")
        assert(image, 43, 43, below, "corner")
        let clear = try render { root in
            scene(root, "multiplyBlendMode") {
                $0.backgroundColor = nil
                $0.addSublayer(self.layer(CGRect(x: -20, y: 20, width: 60, height: 60), self.color(self.above, 0.5)))
            }
        }
        assert(clear, 30, 80, zip(below, above).map { ($0 + $0 * $1) / 2 }, "sublayer")
        assert(clear, 90, 80, below, "beside")
        assert(clear, 70, 150, below, "under")
    }

    func testABlendCanComeAndGo() throws {
        var top: LoomCoreLayer!
        let shown = try render { root in scene(root, nil) { top = $0 } } then: { _ in top.compositingFilter = "multiplyBlendMode" }
        assert(shown, 70, 100, zip(below, above).map { $0 * $1 }, "added")
        let changed = try render { root in scene(root, "multiplyBlendMode") { top = $0 } } then: { _ in top.compositingFilter = "screenBlendMode" }
        assert(changed, 70, 100, zip(below, above).map { $0 + $1 - $0 * $1 }, "changed")
        let plain = try render { scene($0, nil) { $0.shadowOpacity = 1 } }
        let gone = try render { root in
            scene(root, "multiplyBlendMode") {
                $0.shadowOpacity = 1
                top = $0
            }
        } then: { _ in top.compositingFilter = nil }
        XCTAssertEqual(gone.pixels, plain.pixels)
    }

    func testABlendFollowsWhatIsBehind() throws {
        let image = try render { scene($0, "multiplyBlendMode") } then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].backgroundColor = self.color([1, 1, 1])
            root.sublayers![1].frame = CGRect(x: 60, y: 60, width: 30, height: 30)
        }
        assert(image, 70, 70, above, "moved")
        assert(image, 50, 50, [1, 1, 1], "left")
    }

    func testABlendWithAMaskAndABlur() throws {
        for filled in [true, false] {
            let image = try render { root in
                scene(root, "multiplyBlendMode") {
                    let mask = LoomCoreShapeLayer()
                    mask.frame = $0.bounds
                    mask.path = LoomPath(rect: CGRect(x: 0, y: 0, width: 40, height: 120), transform: nil)
                    mask.fillColor = self.color([0, 0, 0])
                    if !filled { mask.opacity = 0.99 }
                    $0.mask = mask
                }
            }
            assert(image, 60, 100, zip(below, above).map { $0 * $1 }, "inside", accuracy: 5)
            assert(image, 90, 100, below, "outside")
        }
        let blurred = try render { root in
            scene(root, "multiplyBlendMode") { $0.filters = [NSNumber(value: 10)] }
        }
        let half = zip(below, above).map { $0 * 0.5 + $0 * $1 * 0.5 }
        assert(blurred, 40, 100, half, "edge", accuracy: 8)
        assert(blurred, 70, 100, zip(below, above).map { $0 * $1 }, "middle", accuracy: 5)
        assert(blurred, 4, 100, below, "far")
    }

    func testABlendKeepsItsBoundsOriginAndTransform() throws {
        let image = try render { root in
            scene(root, "multiplyBlendMode") {
                $0.backgroundColor = nil
                $0.bounds.origin = CGPoint(x: 10, y: 20)
                $0.transform = LoomTransform3D.identity.scaledBy(x: 0.5, y: 0.5, z: 1)
                $0.addSublayer(self.layer(CGRect(x: 10, y: 20, width: 40, height: 40), self.color(self.above)))
            }
        }
        assert(image, 72, 72, zip(below, above).map { $0 * $1 }, "in")
        assert(image, 88, 88, zip(below, above).map { $0 * $1 }, "in")
        assert(image, 68, 72, below, "left")
        assert(image, 93, 88, below, "right")
    }

    func testABlendGrowsWithItsAnimation() throws {
        let begin = Self.thread.clock.origin + 5
        let image = try render(at: begin + 0.5) { root in
            root.addSublayer(layer(CGRect(x: 0, y: 0, width: 200, height: 200), color(below)))
            let top = layer(CGRect(x: 0, y: 0, width: 20, height: 200), color(above))
            top.anchorPoint = .zero
            top.position = .zero
            root.addSublayer(top)
            let grow = LoomBasicAnimation(keyPath: "bounds.size.width")
            grow.fromValue = NSNumber(value: 0)
            grow.toValue = NSNumber(value: 160)
            grow.duration = 1
            grow.beginTime = begin
            grow.timingFunction = LoomMediaTimingFunction(name: .linear)
            top.add(grow, forKey: "grow")
        } then: { root in root.sublayers![1].compositingFilter = "multiplyBlendMode" }
        assert(image, 77, 100, zip(below, above).map { $0 * $1 }, "inside")
        assert(image, 83, 100, below, "outside")
    }

    func testAPictureBlends() throws {
        let white = LoomGraphicsContext(width: 4, height: 4, ctm: .identity)
        white.setFillColor(color(above))
        white.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let picture = LoomCoreImage(drawing: white.drawing())
        let image = try render { root in
            scene(root, "softLightBlendMode") {
                $0.backgroundColor = nil
                $0.contents = picture
                $0.opacity = 0
            }
        }
        assert(image, 70, 100, below, "clear")
        let shown = try render { root in
            scene(root, "multiplyBlendMode") {
                $0.backgroundColor = nil
                $0.contents = picture
            }
        }
        assert(shown, 70, 100, zip(below, above).map { $0 * $1 }, "picture")
    }

    private var windows: [LoomHostWindow] = []

    override func tearDown() {
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    func testABlendOnAPageIsSharpAndCanGo() throws {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        let document = try LoomCompiler.compile("""
        ZStack { VStack { }.frame(width: 100, height: 100).background("#00FFFF").blend("multiply") }
            .frame(width: 300, height: 200).background("#FFFF00")
        """, trust: .app)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: 60)
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        let line = (0..<width).map { pixels[Int(100 * scale) * width + $0] & 0xFFFFFF }
        let left = Int((100 * scale).rounded()), right = Int((200 * scale).rounded())
        XCTAssertEqual(line[left - 2], 0xFFFF00)
        XCTAssertEqual(line[left + 1], 0x00FF00)
        XCTAssertEqual(line[right - 2], 0x00FF00)
        XCTAssertEqual(line[right + 1], 0xFFFF00)
    }
}
