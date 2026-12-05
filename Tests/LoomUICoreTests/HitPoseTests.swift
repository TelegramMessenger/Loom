import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

final class HitPoseTests: XCTestCase {
    private final class BoxMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 40, height: 16) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 16, height: 16) }
    }

    private func posed(_ source: String, size: CGSize = CGSize(width: 400, height: 400)) throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        LayoutEngine(measurer: BoxMeasurer()).layout(runtime.root, in: size)
        runtime.root.forEachDescendant { e in
            LoomHitPose.notePose(e, LoomElementTransform.local(e, e.style, pose: true) != nil)
        }
        return runtime.root
    }

    private func element(_ root: Element, _ id: String) throws -> Element {
        var found: Element?
        root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found)
    }

    func testScaleAndRotationMapHits() throws {
        let root = try posed("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).scale(2).margin(leading: 100, top: 100).id("big")
            Rect().frame(width: 100, height: 20).rotation(90).margin(leading: 100, top: 250).id("turned")
            Rect().frame(width: 40, height: 40).scale(0).margin(leading: 10, top: 10).id("gone")
        }.fillWidth().fillHeight()
        """)
        let big = try element(root, "big")
        let turned = try element(root, "turned")
        let gone = try element(root, "gone")
        XCTAssertEqual(LoomHitPose.drawnFrameInRoot(big), CGRect(x: 80, y: 80, width: 80, height: 80))
        XCTAssertTrue(LoomHitPose.drawnContains(big, CGPoint(x: 85, y: 85)))
        XCTAssertTrue(LoomHitPose.drawnContains(big, CGPoint(x: 155, y: 155)))
        XCTAssertFalse(LoomHitPose.drawnContains(big, CGPoint(x: 75, y: 75)))
        XCTAssertTrue(LoomHitPose.drawnContains(turned, CGPoint(x: 150, y: 220)))
        XCTAssertFalse(LoomHitPose.drawnContains(turned, CGPoint(x: 105, y: 260)))
        XCTAssertFalse(LoomHitPose.drawnContains(gone, CGPoint(x: 30, y: 30)))
        XCTAssertEqual(LoomHitPose.unposedFrameInRoot(big), CGRect(x: 100, y: 100, width: 40, height: 40))
    }

    func testNestedOffsetsAddUpAndLocalPointsAreOwn() throws {
        let root = try posed("""
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Rect().frame(width: 50, height: 50).offset(x: 10, y: 20).id("leaf")
                }.frame(width: 120, height: 120).offset(x: 30, y: 40)
            }.frame(width: 200, height: 200).offset(x: 50, y: 60)
        }.fillWidth().fillHeight()
        """)
        let leaf = try element(root, "leaf")
        XCTAssertEqual(LoomHitPose.drawnFrameInRoot(leaf), CGRect(x: 90, y: 120, width: 50, height: 50))
        XCTAssertEqual(LoomHitPose.drawnPoint(CGPoint(x: 100, y: 130), in: leaf), CGPoint(x: 10, y: 10))
        XCTAssertNotEqual(root.hitFlags & LoomHitPose.hitPosedBelow, 0)
    }

    func testAPerspectiveTiltUnprojectsAndRejectsPointsBehindTheEye() {
        var tilt = CATransform3DIdentity
        tilt.m34 = -1 / 500
        tilt = CATransform3DRotate(tilt, .pi / 3, 0, 1, 0)
        let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        let centre = LoomHitPose.untransform(CGPoint(x: 100, y: 50), tilt, frame)
        XCTAssertEqual(centre.x, 100, accuracy: 1e-9)
        XCTAssertEqual(centre.y, 50, accuracy: 1e-9)
        let edge = LoomHitPose.untransform(CGPoint(x: 150, y: 50), tilt, frame)
        XCTAssertGreaterThan(edge.x, 150, "a plane turned away from the eye spreads the points on it")
        XCTAssertNil(LoomHitPose.unposed(CGPoint(x: 100, y: 50), CATransform3DScale(CATransform3DIdentity, 0, 1, 1), about: .zero))
    }
}
