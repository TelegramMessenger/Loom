import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualGradientAnimationTests: PixelTestCase {
    private var begin: Double { Self.thread.clock.origin + 5 }

    private func gradient(_ configure: (LoomCoreGradientLayer) -> Void) -> LoomCoreGradientLayer {
        let gradient = LoomCoreGradientLayer()
        gradient.frame = CGRect(x: 20, y: 20, width: 160, height: 160)
        gradient.colors = [red, blue]
        configure(gradient)
        return gradient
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

    private func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    @discardableResult
    private func compare(at offset: Double, model: @escaping (LoomCoreGradientLayer) -> Void = { _ in }, file: StaticString = #filePath, line: UInt = #line, _ animate: @escaping (LoomCoreGradientLayer) -> Void) throws -> (Image, Image) {
        var shown: LoomCoreGradientLayer?
        let animated = try render(at: begin + offset, { root in
            let layer = gradient(model)
            animate(layer)
            root.addSublayer(layer)
        }, then: { [begin] root in
            let saved = LoomTransaction.now
            LoomTransaction.now = { begin + offset }
            shown = (root.sublayers![0] as! LoomCoreGradientLayer).presentation()
            LoomTransaction.now = saved
        })
        let presented = try XCTUnwrap(shown, file: file, line: line)
        let still = try render { root in
            let layer = gradient(model)
            layer.colors = presented.colors
            layer.locations = presented.locations
            layer.startPoint = presented.startPoint
            layer.endPoint = presented.endPoint
            root.addSublayer(layer)
        }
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

    func testColoursBlend() throws {
        let (animated, _) = try compare(at: 0.5, model: { $0.colors = [self.green, self.blue] }) {
            $0.add(self.basic("colors", [self.red, self.blue], [self.green, self.blue]), forKey: "c")
        }
        XCTAssertEqual(animated.red(100, 21), 127, accuracy: 4)
        XCTAssertEqual(animated.green(100, 21), 127, accuracy: 4)
    }

    func testLocationsMove() throws {
        let (animated, _) = try compare(at: 0.5, model: { $0.locations = [0.5, 1] }) {
            $0.add(self.basic("locations", [0, 1] as [NSNumber], [0.5, 1] as [NSNumber]), forKey: "l")
        }
        XCTAssertEqual(animated.red(100, 50), 255, accuracy: 4)
    }

    func testTheAxisTurns() throws {
        try compare(at: 0.25, model: { $0.startPoint = self.point(0, 0.5); $0.endPoint = self.point(1, 0.5) }) {
            $0.add(self.basic("startPoint", self.point(0.5, 0), self.point(0, 0.5)), forKey: "s")
            $0.add(self.basic("endPoint", self.point(0.5, 1), self.point(1, 0.5)), forKey: "e")
        }
    }

    func testARadialGradientGrows() throws {
        try compare(at: 0.5, model: {
            $0.type = .radial
            $0.startPoint = self.point(0.5, 0.5)
            $0.endPoint = self.point(1, 1)
        }) {
            $0.add(self.basic("endPoint", self.point(0.6, 0.7), self.point(1, 1)), forKey: "e")
        }
    }

    func testAConicGradientsStartTurns() throws {
        let conic: (LoomCoreGradientLayer) -> Void = {
            $0.type = .conic
            $0.startPoint = self.point(0.5, 0.5)
            $0.endPoint = self.point(0.5, 1)
        }
        try compare(at: 0.5, model: conic) {
            $0.add(self.basic("endPoint", self.point(1, 0.5), self.point(0.5, 1)), forKey: "e")
        }
        try compare(at: 0.5, model: conic) {
            $0.add(self.basic("endPoint", self.point(1, 0.5), self.point(0, 0.4)), forKey: "e")
        }
    }

    func testAConicGradientsCentreMoves() throws {
        try compare(at: 0.5, model: {
            $0.type = .conic
            $0.startPoint = self.point(0.4, 0.5)
            $0.endPoint = self.point(1, 0.5)
        }) {
            $0.add(self.basic("startPoint", self.point(0.6, 0.5), self.point(0.4, 0.5)), forKey: "s")
        }
    }

    func testKeyFramesRunThroughEachColour() throws {
        try compare(at: 0.75) {
            let frames = LoomKeyframeAnimation(keyPath: "colors")
            frames.values = [[self.red, self.blue], [self.green, self.red], [self.blue, self.green]]
            frames.duration = 1
            frames.beginTime = self.begin
            $0.add(frames, forKey: "k")
        }
    }

    func testRemovingTheAnimationGivesBackTheModel() throws {
        let image = try render(at: begin + 0.5, shownFirst: true, { root in
            let layer = gradient { _ in }
            layer.add(basic("colors", [green, green], [green, green]), forKey: "c")
            root.addSublayer(layer)
        }, then: { root in
            root.sublayers![0].removeAllAnimations()
        })
        XCTAssertEqual(image.red(100, 21), 254, accuracy: 4)
        XCTAssertEqual(image.green(100, 21), 0, accuracy: 4)
        XCTAssertEqual(image.blue(100, 178), 254, accuracy: 4)
    }
}
