import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualShapeLayerAnimationTests: PixelTestCase {
    private var begin: Double { Self.thread.clock.origin + 5 }

    private func shape(_ configure: (LoomCoreShapeLayer) -> Void) -> LoomCoreShapeLayer {
        let shape = LoomCoreShapeLayer()
        shape.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let path = LoomMutablePath()
        path.addRect(CGRect(x: 40, y: 40, width: 120, height: 120))
        shape.path = path
        shape.fillColor = red
        shape.strokeColor = blue
        shape.lineWidth = 10
        configure(shape)
        return shape
    }

    private func basic(_ keyPath: String, _ from: Any, _ to: Any) -> LoomBasicAnimation {
        let animation = LoomBasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 1
        animation.beginTime = begin
        animation.timingFunction = LoomMediaTimingFunction(name: .linear)
        return animation
    }

    private func number(_ value: Double) -> NSNumber { NSNumber(value: value) }

    @discardableResult
    private func compare(at offset: Double, model: @escaping (LoomCoreShapeLayer) -> Void = { _ in }, file: StaticString = #filePath, line: UInt = #line, _ animate: @escaping (LoomCoreShapeLayer) -> Void) throws -> (Image, Image) {
        var shown: LoomCoreShapeLayer?
        let animated = try render(at: begin + offset, { root in
            let layer = shape(model)
            animate(layer)
            root.addSublayer(layer)
        }, then: { [begin] root in
            let saved = LoomTransaction.now
            LoomTransaction.now = { begin + offset }
            shown = (root.sublayers![0] as! LoomCoreShapeLayer).presentation()
            LoomTransaction.now = saved
        })
        let presented = try XCTUnwrap(shown, file: file, line: line)
        let still = try render { root in
            let layer = shape(model)
            layer.strokeStart = presented.strokeStart
            layer.strokeEnd = presented.strokeEnd
            layer.lineWidth = presented.lineWidth
            layer.lineDashPhase = presented.lineDashPhase
            layer.fillColor = presented.fillColor
            layer.strokeColor = presented.strokeColor
            root.addSublayer(layer)
        }
        assertSame(animated, still, file: file, line: line)
        for y in stride(from: 2, to: 200, by: 4) {
            for x in stride(from: 2, to: 200, by: 4) {
                let channels = [(animated.red(x, y), still.red(x, y)), (animated.green(x, y), still.green(x, y)), (animated.blue(x, y), still.blue(x, y))]
                guard channels.contains(where: { abs($0.0 - $0.1) > 3 }) else { continue }
                XCTFail("pixel \(x), \(y): \(channels)", file: file, line: line)
                return (animated, still)
            }
        }
        return (animated, still)
    }

    func testStrokeEndDrawsTheStrokeOn() throws {
        let (animated, _) = try compare(at: 0.5) {
            $0.add(self.basic("strokeEnd", self.number(0), self.number(1)), forKey: "e")
        }
        XCTAssertEqual(animated.name(100, 40), "B")
        XCTAssertEqual(animated.name(100, 150), "R")
        XCTAssertEqual(animated.name(100, 160), ".")
    }

    func testStrokeStartTrimsFromTheOtherEnd() throws {
        try compare(at: 0.25) {
            $0.add(self.basic("strokeStart", self.number(0), self.number(1)), forKey: "s")
        }
    }

    func testALineWidthGrows() throws {
        let (animated, _) = try compare(at: 0.5) {
            $0.add(self.basic("lineWidth", self.number(2), self.number(22)), forKey: "w")
        }
        XCTAssertEqual(animated.name(35, 100), "B")
        XCTAssertEqual(animated.name(44, 100), "B")
        XCTAssertEqual(animated.name(33, 100), ".")
        XCTAssertEqual(animated.name(47, 100), "R")
    }

    func testTheColoursBlend() throws {
        let (animated, _) = try compare(at: 0.5) {
            $0.add(self.basic("fillColor", self.red, self.green), forKey: "f")
            $0.add(self.basic("strokeColor", self.blue, self.green), forKey: "c")
        }
        XCTAssertEqual(animated.red(100, 100), 128, accuracy: 3)
        XCTAssertEqual(animated.green(100, 100), 128, accuracy: 3)
        XCTAssertEqual(animated.blue(40, 100), 128, accuracy: 3)
    }

    func testTheDashPhaseMoves() throws {
        try compare(at: 0.5, model: { $0.lineDashPattern = [20, 20] }) {
            $0.add(self.basic("lineDashPhase", self.number(0), self.number(20)), forKey: "d")
        }
    }

    func testRemovalGivesBackTheModelShape() throws {
        let image = try render(at: begin + 0.5, shownFirst: true, { root in
            let layer = shape { _ in }
            layer.add(basic("strokeEnd", number(0), number(0.2)), forKey: "e")
            layer.add(basic("fillColor", green, blue), forKey: "f")
            root.addSublayer(layer)
        }, then: { root in
            root.sublayers![0].removeAllAnimations()
        })
        XCTAssertEqual(image.name(100, 100), "R")
        XCTAssertEqual(image.name(40, 100), "B")
        XCTAssertEqual(image.name(160, 100), "B")
    }
}
