import LoomCompiler
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry
import XCTest
@testable import LoomUI

final class CheckboxLayerTests: XCTestCase {
    private func picture(_ side: Int) throws -> CGImage {
        try XCTUnwrap(LoomRaster.image(in: CGRect(x: 0, y: 0, width: side, height: side), scale: 1) { context in
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        })
    }

    private func checkbox(side: Int, on: Bool = false) throws -> (view: LoomView, layer: CheckboxLayer) {
        let box = try picture(40), tick = try picture(side)
        var theme = LoomTheme.light
        theme.images = { $0 == "box" ? box : $0 == "tick" ? tick : nil }
        let source = "state on = \(on)\nVStack { Image(\"box\").checkmark(\"tick\").selected(on).frame(width: 20, height: 20).id(\"check\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), theme: theme, frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "check")?.renderObject as? CheckboxLayer)
        return (view, layer)
    }

    private func hidden(side: Int, scale: CGFloat) -> CATransform3D {
        let size = CGSize(width: CGFloat(side) / scale, height: CGFloat(side) / scale)
        return CATransform3D(LoomCheckboxMotionPlan.hiddenTransform(pivot: LoomCheckboxMotionPlan.pivot(imageSize: size, scale: scale)))
    }

    private func assertEqual(_ a: CATransform3D, _ b: CATransform3D, line: UInt = #line) {
        XCTAssertTrue(CATransform3DEqualToTransform(a, b), "\(a) \(b)", line: line)
    }

    func testAnUncheckedBoxKeepsItsMarkSmallAroundAWholePixel() throws {
        let (_, layer) = try checkbox(side: 25)
        XCTAssertEqual(layer.mark.opacity, 0)
        XCTAssertNotNil(layer.contents)
        XCTAssertNotNil(layer.mark.contents)
        XCTAssertEqual(layer.mark.bounds, CGRect(x: 0, y: 0, width: 20, height: 20))
        XCTAssertEqual(layer.mark.position, CGPoint(x: 10, y: 10))
        XCTAssertNil(layer.mark.animationKeys())
        assertEqual(layer.mark.transform, hidden(side: 25, scale: layer.mark.contentsScale))
    }

    func testAnInitiallyCheckedBoxAppearsWithoutMotion() throws {
        let (_, layer) = try checkbox(side: 24, on: true)
        XCTAssertEqual(layer.mark.opacity, 1)
        XCTAssertNil(layer.mark.animationKeys())
        assertEqual(layer.mark.transform, CATransform3DIdentity)
    }

    func testCheckingFadesAndSpringsTheMark() throws {
        let (view, layer) = try checkbox(side: 25)
        let small = hidden(side: 25, scale: layer.mark.contentsScale)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertEqual(layer.mark.opacity, 1)
        assertEqual(layer.mark.transform, CATransform3DIdentity)
        let fade = try XCTUnwrap(layer.mark.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual(fade.keyPath, "opacity")
        XCTAssertEqual(fade.duration, 0.2)
        XCTAssertEqual(fade.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual(fade.fromValue as? Float, 0)
        XCTAssertEqual(fade.toValue as? Float, 1)
        let spring = try XCTUnwrap(layer.mark.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertEqual([spring.mass, spring.stiffness, spring.damping], [5, 900, 88])
        let plain = CASpringAnimation()
        (plain.mass, plain.stiffness, plain.damping) = (5, 900, 88)
        XCTAssertEqual(spring.duration, plain.settlingDuration)
        XCTAssertEqual(spring.speed, Float(plain.settlingDuration / 0.3))
        XCTAssertEqual(spring.timingFunction, CAMediaTimingFunction(name: .linear))
        assertEqual(try XCTUnwrap(spring.fromValue as? NSValue).caTransform3DValue, small)
        assertEqual(try XCTUnwrap(spring.toValue as? NSValue).caTransform3DValue, CATransform3DIdentity)
    }

    func testUncheckingPlaysTheSameMotionBackwards() throws {
        let (view, layer) = try checkbox(side: 24, on: true)
        let small = hidden(side: 24, scale: layer.mark.contentsScale)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertEqual(layer.mark.opacity, 0)
        assertEqual(layer.mark.transform, small)
        let fade = try XCTUnwrap(layer.mark.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual(fade.fromValue as? Float, 1)
        XCTAssertEqual(fade.toValue as? Float, 0)
        let spring = try XCTUnwrap(layer.mark.animation(forKey: "transform") as? CASpringAnimation)
        assertEqual(try XCTUnwrap(spring.fromValue as? NSValue).caTransform3DValue, CATransform3DIdentity)
        assertEqual(try XCTUnwrap(spring.toValue as? NSValue).caTransform3DValue, small)
    }

    func testSelectingWithoutMotionStopsARunningOne() throws {
        let (view, layer) = try checkbox(side: 25)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertNotNil(layer.mark.animationKeys())
        layer.setSelected(false, animated: false)
        XCTAssertNil(layer.mark.animationKeys())
        XCTAssertEqual(layer.mark.opacity, 0)
        assertEqual(layer.mark.transform, hidden(side: 25, scale: layer.mark.contentsScale))
        layer.setSelected(true, animated: false)
        layer.reset()
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.mark.contents)
        XCTAssertEqual(layer.mark.opacity, 0)
        assertEqual(layer.mark.transform, hidden(side: 25, scale: layer.mark.contentsScale))
    }
}
