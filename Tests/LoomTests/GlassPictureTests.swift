import XCTest
@testable import LoomCore

final class GlassPictureTests: XCTestCase {
    private let layout = MetalGlassSegmentedLayout(labels: ["Day", "Week"], advances: [23.5, 34], size: .large)

    private func press(glow: Double = 0, big: Double = 0, size: Double = 96, center: CGPoint = .zero) -> MetalGlassPress.State {
        MetalGlassPress.State(scale: 1.25, glowCenter: center, glowSize: size, glowOpacity: glow, bigGlowOpacity: big, active: true)
    }

    private func picture(_ press: MetalGlassPress.State? = nil, _ change: (inout GlassProgramSegmented) -> Void = { _ in }) -> GlassPicture {
        let state = MetalGlassSegmentedLens.State(rect: layout.pillFrames[1], p: 0.5, lifted: true, selected: 1, platter: press ?? self.press(), animating: false)
        var control = GlassProgramSegmented(layout: layout, state: state, dark: false, key: true, origin: CGPoint(x: 30.5, y: 12))
        change(&control)
        return control.picture
    }

    func testEveryVisiblePartOfTheControlChangesItsPicture() {
        let changes: [(String, (inout GlassProgramSegmented) -> Void)] = [
            ("origin x", { $0.origin.x += 1 }), ("origin y", { $0.origin.y += 1 }), ("dark", { $0.dark = true }), ("key", { $0.key = false }),
            ("pill x", { $0.state.rect.origin.x += 0.1 }), ("pill y", { $0.state.rect.origin.y += 0.1 }),
            ("pill width", { $0.state.rect.size.width += 0.1 }), ("pill height", { $0.state.rect.size.height += 0.1 }),
            ("lift", { $0.state.p = 0.6 }), ("lifted", { $0.state.lifted = false }), ("selected", { $0.state.selected = 0 }),
            ("pill layers", { $0.state.pillLayers = 2 }), ("clones", { $0.state.clonesGrouped = true }),
            ("stretch x", { $0.state.lensScale.width = 1.1 }), ("stretch y", { $0.state.lensScale.height = 0.9 }), ("swell", { $0.state.platter.scale = 1.2 }),
            ("labels", { $0.layout.labels[0] = "Year" }), ("size", { $0.layout.size = .regular }),
        ]
        var seen: Set<GlassPicture> = [picture()]
        for (name, change) in changes { XCTAssertTrue(seen.insert(picture(nil, change)).inserted, name) }
        XCTAssertEqual(picture(), picture())
        XCTAssertEqual(picture { $0.state.animating = true }, picture())
    }

    func testAGlowTooWeakToSeeLeavesThePictureAlone() {
        XCTAssertEqual(picture(press(glow: 1e-4, big: 1e-4)), picture())
        XCTAssertEqual(picture(press(glow: 1e-5, size: 90, center: CGPoint(x: 4, y: 5))), picture())
        XCTAssertNotEqual(picture(press(big: 0.5)), picture())
        let glowing = picture(press(glow: 0.5))
        XCTAssertNotEqual(glowing, picture())
        XCTAssertNotEqual(glowing, picture(press(glow: 0.5, size: 90)))
        XCTAssertNotEqual(glowing, picture(press(glow: 0.5, center: CGPoint(x: 4, y: 0))))
        XCTAssertNotEqual(glowing, picture(press(glow: 0.5, center: CGPoint(x: 0, y: 4))))
        var bar = press(glow: 0.5)
        bar.glowBaseSize = 40
        XCTAssertNotEqual(glowing, picture(bar))
        for state in [press(glow: 0.5), press(big: 0.5)] {
            var limited = state
            limited.glowLimit = 1
            XCTAssertNotEqual(picture(state), picture(limited))
        }
        var quiet = press()
        quiet.glowLimit = 1
        XCTAssertEqual(picture(quiet), picture())
    }

    func testThePillAndTheLabelsFollowTheLookAndTheKeyWindow() {
        func offsets(dark: Bool, key: Bool) -> [Double] {
            let state = MetalGlassSegmentedLens(layout: layout, selected: 0).state(at: 0)
            let control = GlassProgramSegmented(layout: layout, state: state, dark: dark, key: key, origin: .zero)
            return [control.pillOffset, control.labelOffset]
        }
        XCTAssertEqual(offsets(dark: false, key: true), [-0.08, -1])
        XCTAssertEqual(offsets(dark: false, key: false), [-0.08, -0.3])
        XCTAssertEqual(offsets(dark: true, key: true), [0.08, 0.95])
        XCTAssertEqual(offsets(dark: true, key: false), [0.08, 0.2])
    }

    func testTheControlSitsInTheMiddleOnWholePoints() {
        let size = layout.controlSize
        XCTAssertEqual(layout.origin(in: CGRect(x: 10.5, y: 4, width: size.width + 99, height: size.height + 4)), CGPoint(x: 60.5, y: 6))
        XCTAssertEqual(layout.origin(in: CGRect(x: 0, y: 0, width: size.width - 20, height: size.height)), CGPoint(x: -10, y: 0))
    }

    func testTheGapBetweenTwoPillsIsSharedBetweenThem() {
        let first = layout.pillFrames[0], second = layout.pillFrames[1]
        XCTAssertNil(layout.pill(at: first.minX - 2.6))
        XCTAssertEqual(layout.pill(at: first.minX - 2.5), 0)
        XCTAssertEqual(layout.pill(at: first.maxX + 2.4), 0)
        XCTAssertEqual(layout.pill(at: second.minX - 2.5), 1)
        XCTAssertEqual(layout.pill(at: second.maxX + 2.4), 1)
        XCTAssertNil(layout.pill(at: second.maxX + 2.5))
        XCTAssertNil(MetalGlassSegmentedLayout(labels: [], advances: [], size: .large).pill(at: 0))
    }
}
