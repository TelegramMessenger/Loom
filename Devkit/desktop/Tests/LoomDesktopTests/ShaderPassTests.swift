import CLoomHost
import Foundation
import LoomCompiler
@testable import LoomCore
@testable import LoomDesktop
import XCTest

final class ShaderPassTests: XCTestCase {
    private static let shaders = """
    shader halves \"\"\"
    LOOM_FILL(halves) { return position.x < u.size.x * 0.5 ? half4(1, 0, 0, 1) : half4(0, 0, 1, 1); }
    \"\"\"
    shader swap \"\"\"
    LOOM_COLOR_EFFECT(swap) { return half4(color.b, color.g, color.r, color.a) * half(loom_arg(u, 0, 1.0)); }
    \"\"\"
    shader mirror \"\"\"
    LOOM_LAYER_EFFECT(mirror) { return layer.sample(float2(u.size.x - position.x, position.y)); }
    \"\"\"
    shader cells \"\"\"
    LOOM_FILL(cells) { return half4(half(inputs.sample0(position / u.size).r), half(inputs.sample1(position / u.size * 2.0).r), 0.0h, 1.0h); }
    \"\"\"
    shader paint \"\"\"
    LOOM_FILL(paint) { return half4(inputs.sample0(position / u.size)); }
    \"\"\"
    shader slow \"\"\"
    LOOM_COLOR_EFFECT(slow) {
        float v = 0;
        for (int i = 0; i < 1000; i++) { v += sin(float(i) * 0.01 + position.x); }
        return color * half(0.5 + 0.5 * fract(v));
    }
    \"\"\"
    """

    private struct Stage {
        let painter: Painter
        let fill: Element
        let session: LoomLayoutSession
        let size = CGSize(width: 40, height: 20)

        init(_ view: String, trusted: Bool = true) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(ShaderPassTests.shaders + "\n" + view, trust: .app), measurer: type)
            painter = Painter(type: type, images: images, document: session.runtime.document)
            painter.trusted = trusted
            XCTAssertNil(painter.paint(session.layout(in: size), size: size, background: .clear))
            fill = try XCTUnwrap(session.runtime.root)
        }

        func picture(magnitude: Double = 1, size: CGSize? = nil, moving: Bool = false, turn: Int = 0) throws -> (bgra: [UInt8], width: Int) {
            guard case let .record(fields) = fill.style.shader else { throw XCTSkip("no shader") }
            let inputs = painter.portableFills.textures.bind(fields["textures"] ?? .null, for: fill, size: self.size, in: painter)
            return try XCTUnwrap(painter.portableFills.picture(fields["value"]?.text ?? "", for: fill, size: size ?? self.size, magnitude: magnitude, arguments: ShaderArguments([], painter.palette),
                                                               inputs: inputs, passes: passes, time: 0, moving: moving, turn: turn))
        }

        var passes: [LoomShaderPass] { painter.passes(fill.style.shader.fields?["passes"] ?? .null) }

        func pixel(_ x: Int, _ y: Int) throws -> [UInt8] {
            let shown = try picture()
            return Array(shown.bgra[(y * shown.width + x) * 4..<(y * shown.width + x) * 4 + 4])
        }
    }

    func testPassesReadTheOneBeforeInOrder() throws {
        let one = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"swap\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual(try one.pixel(5, 5), [255, 0, 0, 255])
        XCTAssertEqual(try one.pixel(35, 5), [0, 0, 255, 255])
        let two = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"swap\", \"args\": [0.6]], [\"shader\": \"mirror\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual(try two.pixel(5, 5), [0, 0, 153, 153])
        XCTAssertEqual(try two.pixel(35, 5), [153, 0, 0, 153])
    }

    func testAPassMayBeSmallerAndABlurMayComeBeforeIt() throws {
        let small = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"mirror\", \"scale\": [0.5, 0.25]]]).frame(width: 40, height: 20)").picture()
        XCTAssertEqual([small.width, small.bgra.count / 4 / small.width], [20, 5])
        XCTAssertEqual(Array(small.bgra[4..<8]), [255, 0, 0, 255])
        let soft = try Stage("MetalView(\"halves\", passes: [[\"blur\": 3, \"edge\": \"extend\"], [\"shader\": \"mirror\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual(try soft.pixel(1, 10), [255, 0, 0, 255])
        let middle = try soft.pixel(20, 10)
        XCTAssertEqual(Double(middle[0]), 128, accuracy: 20)
        XCTAssertEqual(Int(middle[0]) + Int(middle[2]), 255, accuracy: 2)
        let wide = try Stage("MetalView(\"halves\", passes: [[\"blur\": 40, \"edge\": \"extend\"], [\"shader\": \"swap\"]]).frame(width: 40, height: 20)").picture(magnitude: 4)
        XCTAssertEqual(wide.width, 160)
        let row = wide.width * 40 * 4
        XCTAssertEqual(Double(wide.bgra[row]), 176, accuracy: 12)
        XCTAssertEqual(Double(wide.bgra[row + 80 * 4]), 128, accuracy: 6)
    }

    func testNumbersAndNoiseAreReadWithTheirOwnWrap() throws {
        let stage = try Stage("MetalView(\"cells\", textures: [[\"values\": [0, 1, 0.6, 0.2], \"width\": 4, \"height\": 1], [\"noise\": 7, \"width\": 2, \"height\": 1, \"wrap\": \"repeat\", \"filter\": \"nearest\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual(try [5, 15, 25, 35].map { try stage.pixel($0, 5)[2] }, [0, 255, 153, 51])
        let first = UInt32(7) &* 1664525 &+ 1013904223, second = first &* 1664525 &+ 1013904223
        let noise = [UInt8(first >> 24), UInt8(second >> 24)]
        XCTAssertEqual(try [5, 15, 25, 35].map { try stage.pixel($0, 5)[1] }, noise + noise)
    }

    func testAHostImageIsReadAndFollowsItsNextPicture() throws {
        let stage = try Stage("MetalView(\"paint\", textures: [[\"asset\": \"art\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual(try stage.pixel(5, 5), [0, 0, 0, 0])
        let id = loom_image_create()
        defer { loom_image_close(id) }
        stage.painter.images.host = { name, _ in name == "art" ? HostPicture(id: id) : nil }
        XCTAssertTrue(loom_image_show(id, 1, 1, [255, 102, 0, 255], 4))
        XCTAssertEqual(try stage.pixel(5, 5), [0, 102, 255, 255])
        XCTAssertTrue(loom_image_show(id, 1, 1, [0, 102, 255, 255], 4))
        XCTAssertEqual(try stage.pixel(5, 5), [255, 102, 0, 255])
    }

    func testWithoutAppTrustNeitherACustomPassNorATextureRuns() throws {
        let passes = "[[\"shader\": \"swap\"], [\"blur\": 2, \"edge\": \"extend\"]]", view = "MetalView(\"halves\", passes: \(passes)).frame(width: 40, height: 20)"
        XCTAssertEqual(try Stage(view).pixel(5, 5), [255, 0, 0, 255])
        XCTAssertEqual(try Stage(view, trusted: false).pixel(5, 5), [0, 0, 255, 255])
        let cells = "MetalView(\"cells\", textures: [[\"values\": [1], \"width\": 1, \"height\": 1]]).frame(width: 40, height: 20)"
        XCTAssertEqual(try Stage(cells).pixel(5, 5), [0, 0, 255, 255])
        XCTAssertEqual(try Stage(cells, trusted: false).pixel(5, 5), [0, 0, 0, 255])
        XCTAssertEqual(try Stage("MetalView(\"halves\", passes: [[\"blur\": 2]]).frame(width: 40, height: 20)", trusted: false).passes.count, 1)
    }

    func testTheWholeChainIsPaidFromTheBudgetOfAFill() throws {
        let plain = try Stage("MetalView(\"halves\").frame(width: 40, height: 20)"), size = CGSize(width: 800, height: 400)
        let slow = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"slow\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual(try plain.picture(size: size).width, 800)
        let still = try slow.picture(size: size).width, moving = try slow.picture(size: size, moving: true).width
        XCTAssertTrue(still < 400 && moving < still && moving > 8, "\(still) \(moving)")
        let small = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"slow\", \"scale\": 0.125]]).frame(width: 40, height: 20)")
        XCTAssertGreaterThan(try small.picture(size: size).width * 8, still)
    }

    func testAnUnchangedChainIsDrawnOnce() throws {
        let stage = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"swap\"]], textures: [[\"noise\": 1, \"width\": 8, \"height\": 8]]).frame(width: 40, height: 20)")
        _ = try stage.picture()
        let drawn = stage.painter.portableFills.computed
        _ = try stage.picture()
        XCTAssertEqual(stage.painter.portableFills.computed, drawn)
    }
}
