import LoomUICore
import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif

final class LayerValuesTests: XCTestCase {
    private let gravities: [LoomLayerContentsGravity] = [.center, .top, .bottom, .left, .right, .topLeft, .topRight, .bottomLeft, .bottomRight, .resize, .resizeAspect, .resizeAspectFill]
    private let joins: [LoomShapeLayerLineJoin] = [.miter, .round, .bevel]
    private let caps: [LoomShapeLayerLineCap] = [.butt, .round, .square]
    private let shapes: [LoomEmitterLayerEmitterShape] = [.point, .line, .rectangle, .cuboid, .circle, .sphere]
    private let modes: [LoomEmitterLayerEmitterMode] = [.points, .outline, .surface, .volume]
    private let renders: [LoomEmitterLayerRenderMode] = [.unordered, .oldestFirst, .oldestLast, .backToFront, .additive]

    func testMasksAreOneBitPerCornerAndEdge() {
        XCTAssertEqual([LoomCornerMask.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner].map(\.rawValue), [1, 2, 4, 8])
        XCTAssertEqual([LoomEdgeAntialiasingMask.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge].map(\.rawValue), [1, 2, 4, 8])
        let top: LoomCornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        XCTAssertTrue(top.contains(.layerMaxXMinYCorner))
        XCTAssertFalse(top.contains(.layerMinXMaxYCorner))
    }

    func testStringValuesAreTheirNames() {
        XCTAssertEqual(gravities.map(\.rawValue), ["center", "top", "bottom", "left", "right", "topLeft", "topRight", "bottomLeft", "bottomRight", "resize", "resizeAspect", "resizeAspectFill"])
        XCTAssertEqual(joins.map(\.rawValue), ["miter", "round", "bevel"])
        XCTAssertEqual(caps.map(\.rawValue), ["butt", "round", "square"])
        XCTAssertEqual(shapes.map(\.rawValue), ["point", "line", "rectangle", "cuboid", "circle", "sphere"])
        XCTAssertEqual(modes.map(\.rawValue), ["points", "outline", "surface", "volume"])
        XCTAssertEqual(renders.map(\.rawValue), ["unordered", "oldestFirst", "oldestLast", "backToFront", "additive"])
        XCTAssertEqual(LoomEmitterLayerEmitterShape(rawValue: "rectangles").rawValue, "rectangles")
    }

    #if canImport(QuartzCore)
    func testEveryValueIsCoreAnimations() {
        XCTAssertEqual([CACornerMask.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner].map(\.rawValue), [LoomCornerMask.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner].map(\.rawValue))
        XCTAssertEqual([CAEdgeAntialiasingMask.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge].map(\.rawValue), [LoomEdgeAntialiasingMask.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge].map(\.rawValue))
        XCTAssertEqual([CALayerContentsGravity.center, .top, .bottom, .left, .right, .topLeft, .topRight, .bottomLeft, .bottomRight, .resize, .resizeAspect, .resizeAspectFill].map(\.rawValue), gravities.map(\.rawValue))
        XCTAssertEqual([CAShapeLayerLineJoin.miter, .round, .bevel].map(\.rawValue), joins.map(\.rawValue))
        XCTAssertEqual([CAShapeLayerLineCap.butt, .round, .square].map(\.rawValue), caps.map(\.rawValue))
        XCTAssertEqual([CAEmitterLayerEmitterShape.point, .line, .rectangle, .cuboid, .circle, .sphere].map(\.rawValue), shapes.map(\.rawValue))
        XCTAssertEqual([CAEmitterLayerEmitterMode.points, .outline, .surface, .volume].map(\.rawValue), modes.map(\.rawValue))
        XCTAssertEqual([CAEmitterLayerRenderMode.unordered, .oldestFirst, .oldestLast, .backToFront, .additive].map(\.rawValue), renders.map(\.rawValue))
    }
    #endif
}
