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
    shader nothing \"\"\"
    LOOM_FILL(nothing) { return half4(0); }
    \"\"\"
    shader ember \"\"\"
    LOOM_FILL(ember) { return half4(1, 0, 0, 1); }
    \"\"\"
    shader dot \"\"\"
    LOOM_INSTANCE(dot) { return half4(1); }
    \"\"\"
    shader slowFill \"\"\"
    LOOM_FILL(slowFill) {
        float v = 0;
        for (int i = 0; i < 100; i++) { v += sin(float(i) * 0.01 + position.x); }
        return half4(half(fract(v)));
    }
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

        init(_ view: String, trusted: Bool = true, prepare: (Painter) -> Void = { _ in }) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(ShaderPassTests.shaders + "\n" + view, trust: .app), measurer: type)
            painter = Painter(type: type, images: images, document: session.runtime.document)
            painter.trusted = trusted
            prepare(painter)
            painter.paint(session.layout(in: size), size: size, background: .clear)
            fill = try XCTUnwrap(session.runtime.root)
        }

        func picture(magnitude: Double = 1, size: CGSize? = nil, moving: Bool = false, turn: Int = 0) throws -> (bgra: [UInt8], width: Int, waits: Bool) {
            guard case let .record(fields) = fill.style.shader else { throw XCTSkip("no shader") }
            let fills = painter.portableFills, inputs = fills.textures.bind(fields["textures"] ?? .null, for: fill, size: self.size, in: painter)
            let name = fields["value"]?.text ?? "", size = size ?? self.size, arguments = ShaderArguments([], painter.palette)
            if !passes.isEmpty {
                return try XCTUnwrap(fills.chain(name, passes, for: fill, size: size, magnitude: magnitude, arguments: arguments, inputs: inputs, time: 0, moving: moving, turn: turn))
            }
            let made = try XCTUnwrap(fills.picture(name, for: fill, size: size, magnitude: magnitude, arguments: arguments, inputs: inputs, time: 0, moving: moving, turn: turn))
            return (made.bgra, made.width, false)
        }

        @discardableResult
        func paint() -> Double? { painter.paint(session.layout(in: size), size: size, background: .clear) }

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

    func testACostlyChainAtRestIsShownAtOnceAndThenGetsSharp() throws {
        let view = "MetalView(\"halves\", passes: [[\"shader\": \"slow\"], [\"blur\": 2], [\"shader\": \"mirror\"]]).frame(width: 40, height: 20)", size = CGSize(width: 336, height: 211)
        let stage = try Stage(view), once = try Stage(view)
        (stage.painter.portableFills.drawsOneFrame, once.painter.portableFills.drawsOneFrame) = (false, true)
        let sharp = try once.picture(size: size)
        XCTAssertFalse(sharp.waits)
        XCTAssertEqual(sharp.width, 336)
        var shown = try stage.picture(size: size), frames = 0
        XCTAssertTrue(shown.waits && shown.width > 60 && shown.width < 336, "\(shown.width)")
        while shown.waits, frames < 60 {
            _ = stage.painter.portableFills.finish(turn: 0)
            shown = try stage.picture(size: size)
            frames += 1
        }
        XCTAssertTrue((2..<40).contains(frames), "\(frames)")
        XCTAssertEqual(shown.width, 336)
        XCTAssertEqual(shown.bgra, sharp.bgra)
    }

    func testMovingChainsLeaveTheOtherFillsTheirShare() throws {
        let slow = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"slow\"]]).frame(width: 40, height: 20)"), size = CGSize(width: 800, height: 400)
        let others = try (0..<3).map { _ in try Stage("MetalView(\"halves\").frame(width: 40, height: 20)").fill }, fills = slow.painter.portableFills
        func plain(_ e: Element) throws -> Int {
            try XCTUnwrap(fills.picture("slowFill", for: e, size: size, magnitude: 1, arguments: ShaderArguments([], slow.painter.palette), time: 0, moving: true, turn: 0)).width
        }
        let alone = try plain(others[0])
        _ = fills.finish(turn: 0)
        let first = try slow.picture(size: size, moving: true).width
        let second = try XCTUnwrap(fills.chain("halves", slow.passes, for: others[1], size: size, magnitude: 1, arguments: ShaderArguments([], slow.painter.palette), time: 0, moving: true, turn: 0)).width
        XCTAssertTrue(first > second && second > 8, "\(first) \(second)")
        XCTAssertEqual(try plain(others[2]), alone)
        XCTAssertLessThan(alone, 800)
    }

    func testAFillMayBeAPassLikeWalletCardBevelButAnInstanceMayNot() throws {
        let fill = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"halves\", \"scale\": 0.5], [\"shader\": \"swap\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual(try fill.pixel(5, 5), [255, 0, 0, 255])
        XCTAssertThrowsError(try Stage("MetalView(\"halves\", passes: [[\"shader\": \"dot\"]]).frame(width: 40, height: 20)"))
    }

    func testNineLargeTexturesTakeTurnsWhenMemoryGetsFree() throws {
        let stage = try Stage("""
        state seed = 0
        state many = true
        HStack(spacing: 0) {
            for i in [0, 1, 2, 3, 4, 5, 6, 7, 8] key i {
                if many || i == 8 { MetalView("paint", textures: [["noise": seed + i, "width": 1024, "height": 1024]]).frame(width: 4, height: 4) }
            }
        }
        """)
        let textures = stage.painter.portableFills.textures
        XCTAssertEqual([textures.openCount, textures.opened], [8, 9])
        for _ in 0..<3 { stage.paint() }
        XCTAssertEqual([textures.openCount, textures.opened], [8, 9])
        stage.session.runtime.set("many", .bool(false))
        XCTAssertNotNil(stage.paint())
        stage.paint()
        XCTAssertEqual([textures.openCount, textures.opened], [1, 10])
        XCTAssertNil(stage.paint())
        for seed in 1...3 {
            stage.session.runtime.set("seed", .int(seed * 100))
            stage.paint()
            stage.paint()
            XCTAssertEqual(textures.openCount, 1)
        }
    }

    func testOneImageInTwoViewsIsOneTextureEvenWhenItIsAlsoBlurred() throws {
        let id = loom_image_create()
        defer { loom_image_close(id) }
        XCTAssertTrue(loom_image_show(id, 1, 1, [255, 102, 0, 255], 4))
        let stage = try Stage("""
        HStack(spacing: 0) {
            Image("art").frame(width: 10, height: 10).blur(8)
            MetalView("paint", textures: [["asset": "art"]]).frame(width: 10, height: 10)
            MetalView("paint", textures: [["asset": "art", "wrap": "repeat"]]).frame(width: 10, height: 10)
        }
        """) { $0.images.host = { name, _ in name == "art" ? HostPicture(id: id) : nil } }
        for _ in 0..<3 { stage.paint() }
        let fills = stage.painter.portableFills
        XCTAssertEqual([fills.textures.openCount, fills.textures.opened, fills.computed], [1, 1, 2])
    }

    func testAPictureIsAskedForInASizeThatFits() {
        XCTAssertEqual(ShaderTextures.request(CGSize(width: 100, height: 50), 2), CGSize(width: 100, height: 50))
        for size in [CGSize(width: 600, height: 600), CGSize(width: 4000, height: 10), CGSize(width: 513, height: 512)] {
            let asked = ShaderTextures.request(size, 2)
            XCTAssertTrue(ShaderInput.accepts(Int((asked.width * 2).rounded(.up)), Int((asked.height * 2).rounded(.up))), "\(asked)")
            XCTAssertEqual(Double(asked.width / asked.height), Double(size.width / size.height), accuracy: 0.01)
        }
    }

    private func shot(_ view: String) throws -> [UInt8] {
        let size = CGSize(width: 40, height: 20), screen = try Screen(document: LoomCompiler.compile(Self.shaders + "\n" + view, trust: .app), title: "", size: size, state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["pass.loom", "--scale", "1", "--shot", file.path])))
        return try DocumentShaderTests.unpacked(Data(contentsOf: file), 40, 20)
    }

    private func color(_ shown: [UInt8], _ x: Int) -> [UInt8] { Array(shown[(10 * 40 + x) * 4..<(10 * 40 + x) * 4 + 3]) }

    func testATurnedViewThatCannotBlendLeavesThePassesOut() throws {
        func card(_ turn: String) -> String {
            """
            ZStack {
                Rect().fill("#0000FF").fillWidth().fillHeight()
                ZStack { MetalView("nothing", passes: [["shader": "ember"]]).fillWidth().fillHeight() }.fillWidth().fillHeight().blend("plusL")
            }.frame(width: 40, height: 20)\(turn)
            """
        }
        XCTAssertEqual(color(try shot(card("")), 20), [255, 0, 255])
        XCTAssertEqual(color(try shot(card(".rotation(20)")), 20), [0, 0, 255])
    }

    func testPassesAreOnTheScreen() throws {
        let plain = try shot("MetalView(\"halves\").frame(width: 40, height: 20)")
        XCTAssertEqual([color(plain, 2), color(plain, 19), color(plain, 37)], [[255, 0, 0], [255, 0, 0], [0, 0, 255]])
        let swapped = try shot("MetalView(\"halves\", passes: [[\"shader\": \"swap\"]]).frame(width: 40, height: 20)")
        XCTAssertEqual([color(swapped, 2), color(swapped, 37)], [[0, 0, 255], [255, 0, 0]])
        for passes in ["[[\"blur\": 3, \"edge\": \"extend\"]]", "[[\"shader\": \"mirror\"], [\"blur\": 3, \"edge\": \"extend\"], [\"shader\": \"mirror\"]]"] {
            let soft = try shot("MetalView(\"halves\", passes: \(passes)).frame(width: 40, height: 20)")
            XCTAssertEqual(color(soft, 2), [255, 0, 0], passes)
            XCTAssertTrue((110...150).contains(color(soft, 19)[0]) && (105...145).contains(color(soft, 19)[2]), "\(passes) \(color(soft, 19))")
        }
        for (width, height) in [(1.0, 1.0), (0.5, 20), (40, 0.5)] {
            _ = try shot("MetalView(\"halves\", passes: [[\"blur\": 100], [\"shader\": \"mirror\", \"scale\": 0.125], [\"blur\": [0, 5]]]).frame(width: \(width), height: \(height))")
        }
    }

    func testAnUnchangedChainIsDrawnOnce() throws {
        let stage = try Stage("MetalView(\"halves\", passes: [[\"shader\": \"swap\"]], textures: [[\"noise\": 1, \"width\": 8, \"height\": 8]]).frame(width: 40, height: 20)")
        _ = try stage.picture()
        let drawn = stage.painter.portableFills.computed
        _ = try stage.picture()
        XCTAssertEqual(stage.painter.portableFills.computed, drawn)
    }
}
