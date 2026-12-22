import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomGeometry
@testable import LoomUI

final class GlassPortableTests: XCTestCase {
    func testGlassMetricsAndStyleDecisions() {
        let metrics = LoomGlassMetrics.metrics(CGSize(width: 80, height: 40))
        XCTAssertEqual(metrics.bleed, 14)
        XCTAssertEqual(metrics.refraction, -20)
        XCTAssertEqual(metrics.refractionHeight, 10)
        XCTAssertEqual(LoomGlassMetrics.clampedRadius(40, size: CGSize(width: 80, height: 20)), 10)
        XCTAssertEqual(LoomGlassMetrics.rgba([0.2, 0.8]), [0.2, 0.2, 0.2, 0.8])
        XCTAssertEqual(LoomGlassMetrics.roundedComponents([0.1234]), [0.123])
        let key = LoomGlassKey(dark: true, tint: [1, 1, 1, 0.3], shaped: true)
        XCTAssertEqual(key, LoomGlassKey(dark: true, tint: [1, 1, 1, 0.3], shaped: true))
        let backdrop: Value = .record(["material": .string("glass"), "radius": .int(12), "tintAlpha": .double(0.4), "clip": .bool(true), "forceBlur": .bool(true), "appearance": .string("dark")])
        XCTAssertTrue(LoomGlassStyle.isGlass(backdrop))
        XCTAssertEqual(LoomGlassStyle.radius(backdrop, fallback: 16), 12)
        XCTAssertEqual(LoomGlassStyle.defaultRadius(styleRadius: 0), 16)
        XCTAssertEqual(LoomGlassStyle.appearance(backdrop), "dark")
        XCTAssertTrue(LoomGlassStyle.resolvedDark(appearance: "chrome", themeDark: false, chromeDark: true))
        XCTAssertEqual(LoomGlassStyle.tintAlpha(backdrop), 0.4)
        XCTAssertTrue(LoomGlassStyle.forceBlur(backdrop))
        XCTAssertTrue(LoomGlassStyle.clipEnabled(backdrop))
        XCTAssertEqual(LoomGlassStyle.poolKey(appearance: "dark", forceBlur: true), "dark#blur")
        XCTAssertEqual(LoomGlassStyle.tintComponents(.list([.double(1.2), .double(-1), .double(0.5)])), [1, 0, 0.5])
        XCTAssertTrue(LoomGlassStyle.parks(frame: CGRect(x: 0, y: 0, width: 10, height: 10), visible: CGRect(x: 400, y: 0, width: 10, height: 10), mounted: false))
        XCTAssertFalse(LoomGlassStyle.shouldRecheck(last: CGRect(x: 0, y: 0, width: 100, height: 100), visible: CGRect(x: 10, y: 10, width: 100, height: 100), travel: 5))
        XCTAssertEqual(LoomGlassStyle.heldSize(current: CGSize(width: 10, height: 40), next: CGSize(width: 30, height: 20)), CGSize(width: 30, height: 40))
        XCTAssertTrue(LoomGlassStyle.shouldMorph(resized: true, previous: CGSize(width: 8, height: 8), animating: true))
    }

    func testPlacementMotionRemainingCurveAndGeometrySampling() throws {
        XCTAssertTrue(LoomGlassPlacementCurve.isGeometryPath("position.x"))
        XCTAssertFalse(LoomGlassPlacementCurve.isGeometryPath("opacity"))
        XCTAssertEqual(LoomGlassPlacementCurve.springDuration(mass: 1, stiffness: 100), 2 * .pi * sqrt(0.01), accuracy: 0.0001)
        let frame = LoomGlassPlacementFrame(position: CGPoint(x: 20, y: 30), bounds: CGRect(x: 0, y: 0, width: 40, height: 10), anchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(frame.origin, CGPoint(x: 0, y: 25))
        XCTAssertEqual(frame.unrotatedFrame, CGRect(x: 0, y: 25, width: 40, height: 10))
        let sampled = LoomGlassPlacementFrame(position: CGPoint(x: 24, y: 30), bounds: CGRect(x: 0, y: 0, width: 50, height: 10), anchor: CGPoint(x: 0.5, y: 0.5))
        let adjusted = LoomGlassPlacementFrame.adjustedInitialFrame(CGRect(x: 0, y: 25, width: 40, height: 10), sampled: sampled, model: frame, isMember: true)
        XCTAssertEqual(adjusted.width, 50)
    }

    func testTouchTargetingAndPressTransform() throws {
        let runtime = try runtime("""
        VStack {
            Rect().frame(width: 80, height: 32).glass(radius: 16, interactive: true).id("glass")
            Text("Hi").id("label")
        }
        """)
        let glass = try XCTUnwrap(find(runtime.root, "glass"))
        let label = try XCTUnwrap(find(runtime.root, "label"))
        XCTAssertTrue(LoomGlassTouchPlan.isInteractive(glass))
        XCTAssertTrue(LoomGlassTouchPlan.target(label) === glass || LoomGlassTouchPlan.target(glass) === glass)
        XCTAssertTrue(LoomGlassTouchPlan.target(glass) === glass)
        let identity = LoomGlassTouchPlan.stretch(size: CGSize(width: 80, height: 32), tracking: false, delta: CGPoint(x: 10, y: 0))
        XCTAssertEqual(identity, .identity)
        let pressed = LoomGlassTouchPlan.stretch(size: CGSize(width: 80, height: 32), tracking: true, delta: .zero)
        XCTAssertGreaterThan(pressed.scaleX, 1)
        XCTAssertEqual(pressed.scaleX, pressed.scaleY)
        let stretched = LoomGlassTouchPlan.stretch(size: CGSize(width: 80, height: 32), tracking: true, delta: CGPoint(x: 12, y: 0))
        XCTAssertNotEqual(stretched.scaleX, stretched.scaleY)
    }

    func testPressMediaGeometry() throws {
        let runtime = try runtime("""
        VStack {
            Rect().frame(width: 40, height: 20).id("parent")
            Text("Hi").id("child")
        }
        """)
        let parent = try XCTUnwrap(find(runtime.root, "parent"))
        let child = try XCTUnwrap(find(runtime.root, "child"))
        XCTAssertTrue(LoomGlassPressGeometry.isInside(child, runtime.root))
        XCTAssertFalse(LoomGlassPressGeometry.isInside(parent, child))
        let frame = LoomGlassPressGeometry.unpressedFrame(CGRect(x: 10, y: 20, width: 8, height: 10), center: CGPoint(x: 10, y: 20), translation: CGPoint(x: 4, y: 6), scaleX: 2, scaleY: 2)
        XCTAssertEqual(frame.origin.x, 8)
        XCTAssertEqual(frame.size.width, 4)
    }

    func testGroupRolePlacementAndPressMath() throws {
        XCTAssertTrue(LoomGlassGroupLogic.blends(spacing: 8))
        XCTAssertFalse(LoomGlassGroupLogic.blends(spacing: 0))
        XCTAssertTrue(LoomGlassGroupLogic.translationOnly(.identity.translatedBy(x: 4, y: 5, z: 0)))
        XCTAssertFalse(LoomGlassGroupLogic.translationOnly(.identity.scaledBy(x: 2, y: 1, z: 1)))
        let scaled = LoomGlassGroupLogic.scaledFrame(CGRect(x: 10, y: 10, width: 20, height: 10), scale: 2, anchor: CGPoint(x: 10, y: 10))
        XCTAssertEqual(scaled, CGRect(x: 10, y: 10, width: 40, height: 20))
        XCTAssertTrue(LoomGlassGroupLogic.paintsBetweenMembers(.rect))
        XCTAssertFalse(LoomGlassGroupLogic.paintsBetweenMembers(.text))
        XCTAssertTrue(LoomGlassGroupLogic.shouldHoldWidth(current: CGSize(width: 40, height: 20), next: CGSize(width: 80, height: 20)))
        XCTAssertTrue(LoomGlassGroupLogic.membersFit(kept: CGRect(x: 0, y: 0, width: 40, height: 20), frames: [CGRect(x: 0, y: 0, width: 10, height: 10), .null]))
        var press = LoomTransform3D.identity.scaledBy(x: 1.2, y: 1.2, z: 1)
        let placed = LoomGlassGroupLogic.pressMemberTransform(press, frame: CGRect(x: 0, y: 0, width: 20, height: 10), anchor: CGPoint(x: 4, y: 5), released: false)
        XCTAssertEqual(placed.m41, (1.2 - 1) * (10 - 4), accuracy: 0.0001)
        press = LoomGlassGroupLogic.pressMemberTransform(press, frame: .zero, anchor: .zero, released: true)
        XCTAssertEqual(press.m11, 1.2)
        let runtime = try runtime("""
        VStack {
            Rect().fill(.accent).frame(width: 80, height: 32).glass(radius: 16).id("glass")
        }
        """)
        let glass = try XCTUnwrap(find(runtime.root, "glass"))
        let role = LoomGlassGroupLogic.role(style: glass.style, kind: glass.kind, glass: true, interactive: false, drawnCornersClip: false, hasMotionKeyframes: false, hasBackgroundKeyframes: false, hasBlurKeyframes: false, hasShadowKeyframes: false, declaresBackground: false, raisedOrLowered: false)
        XCTAssertTrue(role.hasGlass)
        XCTAssertFalse(role.isBoundary)
        XCTAssertTrue(LoomGlassGroupLogic.isPlainLeaf(kind: .text, childrenEmpty: true, backdrop: .null, glassGroup: -1))
    }

    func testSegmentLayoutSelectionAndLensTiming() throws {
        XCTAssertEqual(LoomSegmentsGeometry.iconsExtent(2), 2 + 36 + 1)
        XCTAssertEqual(LoomSegmentsGeometry.iconX(textWidth: 10, index: 1), 10 + 2 + 19)
        XCTAssertEqual(LoomSegmentsGeometry.itemSize(text: CGSize(width: 20, height: 12), iconCount: 1), CGSize(width: 40, height: 18))
        let overlapping = LoomSegmentsGeometry.overlappingFrames(labelWidths: [10, 20], height: 30)
        XCTAssertEqual(overlapping[0], CGRect(x: 0, y: 0, width: 34, height: 30))
        XCTAssertEqual(overlapping[1].minX, 26)
        XCTAssertEqual(LoomSegmentsGeometry.nearestSlot(to: 20, frames: overlapping), 0)
        let widths = try XCTUnwrap(LoomSegmentsGeometry.slotWidths(itemWidths: [40, 80], availableWidth: 200, paddingAllowance: 6))
        XCTAssertEqual(widths.reduce(0, +), 200)
        XCTAssertNil(LoomSegmentsGeometry.slotWidths(itemWidths: [300], availableWidth: 100, paddingAllowance: 6))
        XCTAssertTrue(LoomSegmentsGeometry.isTinted(.record(["tint": .string("accent")])))
        XCTAssertEqual(LoomGlassStyle.field(LoomSegmentsGeometry.glass(.null), "material")?.text, "glass")
        let slots = [CGRect(x: 0, y: 0, width: 40, height: 20), CGRect(x: 40, y: 0, width: 60, height: 20)]
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: 0.5, slots: slots), CGRect(x: 20, y: 0, width: 50, height: 20))
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: 20, slots: slots), 0)
        XCTAssertEqual(LoomSegmentsGeometry.mirroredFrames(slots, width: 100, rightToLeft: true)[0].minX, 60)
        let compact = LoomCompactSegmentStyle(height: 28, fontSize: 12, minimumSlotWidth: 44, titleInset: 8, selectionInset: 2, springDuration: 0.3, track: .token("surface"), selection: .token("card"), inactiveText: .token("secondary"))
        XCTAssertEqual(compact.slotWidths([CGSize(width: 10, height: 12)]), [44])
        XCTAssertEqual(LoomSegmentsGeometry.controlHeight(compact: true, compactStyle: compact, boundsHeight: 40), 28)
        XCTAssertEqual(LoomSegmentsGeometry.maximumScrollOffset(overlapping: false, slotWidths: [80, 80], availableWidth: 100), 60)
        XCTAssertEqual(LoomSegmentsGeometry.clampedScroll(90, maximum: 60), 60)
        XCTAssertEqual(LoomSegmentsGeometry.wheelDelta(deltaX: 0, deltaY: 5, shift: true), 5)
        XCTAssertTrue(LoomSegmentsGeometry.acceptsWheel(maximumScrollOffset: 10, delta: 4, deltaY: 1))
        XCTAssertEqual(LoomSegmentsGeometry.pressedIndex(at: CGPoint(x: 50, y: 4), slots: slots, compact: false, overlapping: false, rightToLeft: false), 1)
        XCTAssertTrue(LoomSegmentsGeometry.dragMoved(from: .zero, to: CGPoint(x: 3, y: 0), alreadyMoved: false, compact: false, bounds: CGRect(x: 0, y: 0, width: 100, height: 20)))
        XCTAssertEqual(LoomSegmentsGeometry.dragScrollOffset(startOffset: 10, startX: 20, currentX: 8, rightToLeft: false), 22)
        XCTAssertTrue(LoomSegmentsGeometry.acceptsRelease(compact: false, overlapping: false, moved: true, bounds: CGRect(x: 0, y: 0, width: 10, height: 10), point: CGPoint(x: 40, y: 40)))
        XCTAssertEqual(LoomSegmentsGeometry.selectedIndex(value: 1.9, count: 3, overlapping: false), 1)
        XCTAssertEqual(LoomSegmentsGeometry.selectedIndex(value: 9, count: 3, overlapping: false), 2)
        XCTAssertEqual(LoomSegmentsGeometry.clampedPosition(4, count: 3), 2)
        XCTAssertTrue(LoomSegmentsLensTiming.shouldTravel(resting: CGRect(x: 0, y: 0, width: 10, height: 10), target: CGRect(x: 20, y: 0, width: 10, height: 10)))
        XCTAssertEqual(LoomSegmentsLensTiming.remainingLift(started: 1, now: 1.1), 0.25, accuracy: 0.0001)
        XCTAssertEqual(LoomSegmentsLensTiming.liftedFrame(CGRect(x: 10, y: 10, width: 20, height: 10)), CGRect(x: 0, y: 2, width: 40, height: 26))
        XCTAssertEqual(LoomSegmentsWheelAxis.resolve(travel: CGPoint(x: 5, y: 1)), .horizontal)
        XCTAssertEqual(LoomSegmentsTransition.spring(0.4), .spring(0.4))
    }

    func testWaveUniformsAtlasMaskAndPlayback() {
        let slot = LoomGlassWaveDrawing.Slot(x: 2, y: 3, width: 10, height: 8)
        let uniforms = LoomGlassWaveDrawing.uniforms(colors: [1, 0, 0, 1, 0, 1, 0, 1], size: CGSize(width: 40, height: 20), slot: slot, mode: .glass, dark: true, crests: 3)
        XCTAssertEqual(uniforms.count, 8 + 12 + 12 + 20)
        XCTAssertEqual(uniforms[uniforms.count - 6], 1)
        let layout = LoomGlassWaveAtlasLayout.layout([(width: 10, height: 8), (width: 12, height: 6)])
        XCTAssertEqual(layout.slots.count, 3)
        XCTAssertEqual(layout.slots[0][0].x, 1)
        XCTAssertTrue(LoomGlassWaveAtlasLayout.fits(width: layout.width, height: layout.height))
        XCTAssertEqual(LoomGlassWaveAtlasLayout.nextPhase(2), 0)
        let rect = LoomGlassWaveAtlasLayout.rect(slot, textureWidth: 20, textureHeight: 16)
        XCTAssertEqual(rect.origin.x, 0.1)
        XCTAssertEqual(LoomGlassWaveMaskLayout.radius(rest: 35, width: 20), 10)
        XCTAssertEqual(LoomGlassWaveMaskLayout.overflowFrame(size: CGSize(width: 40, height: 50), rest: 35), CGRect(x: 0, y: 35, width: 40, height: 15))
        XCTAssertEqual(LoomGlassWaveMaskLayout.overflowLocations(edgeInset: 0.2).count, 6)
        XCTAssertEqual(LoomGlassWavePlayback.clampedStep(0), 1 / 60)
        XCTAssertEqual(LoomGlassWavePlayback.clampedStep(1), 0.05)
        XCTAssertEqual(LoomGlassWavePlayback.mode(flat: false, hasBackdrop: true), .glass)
        XCTAssertTrue(LoomGlassWavePlayback.animates(flat: false, reducesMotion: false, discSettled: nil, animated: true, active: true))
        XCTAssertFalse(LoomGlassWavePlayback.animates(flat: true, reducesMotion: false, discSettled: false, animated: true, active: true))
        XCTAssertEqual(LoomGlassWavePlayback.faded(from: [0, 0], target: [10, 20], elapsed: 0.15), [5, 10])
        XCTAssertEqual(LoomGlassWavePlayback.components([0.2, 0.5]), [0.2, 0.2, 0.2, 0.5])
        XCTAssertEqual(LoomGlassWavePlayback.pixelSize(point: 10.2, scale: 2), 21)
        XCTAssertTrue(LoomGlassWavePlayback.fitsSurface(width: 100, height: 100))
        var model = LoomGlassWaveModel(crests: 3, seed: 7)
        model.setLevel(0.5)
        model.advance(by: 1 / 60)
        XCTAssertGreaterThan(model.parameters(width: 40, spec: LoomGlassWaveSpec()).count, 0)
        var disc = LoomGlassDiscModel(seed: 3)
        disc.setLevel(0.4)
        disc.advance(by: 1 / 60)
        XCTAssertGreaterThanOrEqual(disc.level, 0)
    }

    private func runtime(_ source: String) throws -> LoomRuntime {
        LoomRuntime(document: try Document(data: LoomCompiler.compile(source).encoded()))
    }

    private func find(_ root: Element, _ id: String) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let found = find(child, id) { return found }
        }
        return nil
    }
}
