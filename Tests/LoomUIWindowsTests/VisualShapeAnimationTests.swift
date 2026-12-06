import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualShapeAnimationTests: PixelTestCase {
    private var begin: Double { Self.thread.clock.origin + 5 }

    private func linear(_ animation: LoomPropertyAnimation) -> LoomPropertyAnimation {
        animation.duration = 1
        animation.beginTime = begin
        animation.timingFunction = LoomMediaTimingFunction(name: .linear)
        return animation
    }

    private func basic(_ keyPath: String, _ from: Any, _ to: Any) -> LoomPropertyAnimation {
        let animation = LoomBasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        return linear(animation)
    }

    private func frames(_ keyPath: String, _ values: [Any]) -> LoomPropertyAnimation {
        let animation = LoomKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        return linear(animation)
    }

    private func assertSame(_ animated: Image, _ still: Image, file: StaticString = #filePath, line: UInt = #line) {
        for y in stride(from: 10, to: 200, by: 20) {
            for color: Character in ["R", "G", "B"] {
                let shown = animated.row(y, color), expected = still.row(y, color)
                guard let expected else {
                    XCTAssertNil(shown, "row \(y) \(color)", file: file, line: line)
                    continue
                }
                assertSpan(shown, expected, within: 1, file: file, line: line)
            }
        }
    }

    func testBoundsSizeGrowsAboutTheAnchor() throws {
        let animated = try render(at: begin + 0.5) { root in
            let square = layer(CGRect(x: 90, y: 90, width: 20, height: 20), red)
            square.add(basic("bounds", CGRect(x: 0, y: 0, width: 20, height: 20), CGRect(x: 0, y: 0, width: 100, height: 60)), forKey: "bounds")
            root.addSublayer(square)
        }
        let still = try render { root in
            root.addSublayer(layer(CGRect(x: 70, y: 80, width: 60, height: 40), red))
        }
        assertSpan(animated.row(100, "R"), 70...129, within: 1)
        assertSame(animated, still)
    }

    func testOneSizeComponentAnimatesAlone() throws {
        let animated = try render(at: begin + 0.25) { root in
            let square = layer(CGRect(x: 90, y: 90, width: 20, height: 20), red)
            square.add(basic("bounds.size.height", NSNumber(value: 20.0), NSNumber(value: 100.0)), forKey: "height")
            root.addSublayer(square)
        }
        assertSpan(animated.column(100, "R"), 80...119, within: 1)
    }

    func testABoundsOriginMovesTheSublayers() throws {
        let animated = try render(at: begin + 0.5) { root in
            let parent = layer(root.bounds)
            parent.addSublayer(layer(CGRect(x: 40, y: 90, width: 20, height: 20), red))
            parent.add(basic("bounds", CGRect(x: 0, y: 0, width: 200, height: 200), CGRect(x: -100, y: -40, width: 200, height: 200)), forKey: "bounds")
            root.addSublayer(parent)
        }
        let still = try render { root in
            let parent = layer(root.bounds)
            parent.bounds.origin = CGPoint(x: -50, y: -20)
            parent.addSublayer(layer(CGRect(x: 40, y: 90, width: 20, height: 20), red))
            root.addSublayer(parent)
        }
        assertSpan(animated.row(120, "R"), 90...109, within: 1)
        assertSame(animated, still)
    }

    func testABoundsOriginComposesWithASublayerTransform() throws {
        func parent(_ root: LoomCoreLayer) -> LoomCoreLayer {
            let parent = layer(root.bounds)
            parent.sublayerTransform = LoomTransform3D(scaleX: 1.5, y: 0.5, z: 1)
            parent.addSublayer(layer(CGRect(x: 40, y: 90, width: 20, height: 20), red))
            root.addSublayer(parent)
            return parent
        }
        let animated = try render(at: begin + 0.5) { root in
            parent(root).add(basic("bounds", CGRect(x: 0, y: 0, width: 200, height: 200), CGRect(x: -60, y: -40, width: 200, height: 200)), forKey: "bounds")
        }
        let still = try render { root in
            parent(root).bounds.origin = CGPoint(x: -30, y: -20)
        }
        assertSame(animated, still)
    }

    func testAClippedLayerClipsToItsAnimatedSize() throws {
        let animated = try render(at: begin + 0.5) { root in
            let clip = layer(CGRect(x: 50, y: 50, width: 40, height: 40))
            clip.masksToBounds = true
            clip.addSublayer(layer(CGRect(x: 0, y: 0, width: 200, height: 200), green))
            clip.add(basic("bounds.size.width", NSNumber(value: 40.0), NSNumber(value: 120.0)), forKey: "width")
            root.addSublayer(clip)
        }
        assertSpan(animated.row(70, "G"), 30...109, within: 1)
    }

    func testBoundsKeyFramesInterpolateAllFourComponents() throws {
        let animated = try render(at: begin + 0.25) { root in
            let square = layer(CGRect(x: 90, y: 90, width: 20, height: 20), red)
            square.add(frames("bounds", [CGRect(x: 0, y: 0, width: 20, height: 20), CGRect(x: 0, y: 0, width: 100, height: 20), CGRect(x: 0, y: 0, width: 20, height: 100)]), forKey: "bounds")
            root.addSublayer(square)
        }
        assertSpan(animated.row(100, "R"), 70...129, within: 1)
        assertSpan(animated.column(100, "R"), 90...109, within: 1)
    }

    func testABackgroundColorBlendsItsComponents() throws {
        let animated = try render(at: begin + 0.25) { root in
            let square = layer(CGRect(x: 90, y: 90, width: 20, height: 20), red)
            square.add(basic("backgroundColor", red, blue), forKey: "color")
            root.addSublayer(square)
        }
        XCTAssertEqual(animated.red(100, 100), 191, accuracy: 2)
        XCTAssertEqual(animated.green(100, 100), 0, accuracy: 2)
        XCTAssertEqual(animated.blue(100, 100), 64, accuracy: 2)
    }

    func testBackgroundColorKeyFramesStepThroughTheirValues() throws {
        let animated = try render(at: begin + 0.75) { root in
            let square = layer(CGRect(x: 90, y: 90, width: 20, height: 20), red)
            square.add(frames("backgroundColor", [red, green, blue]), forKey: "color")
            root.addSublayer(square)
        }
        XCTAssertEqual(animated.red(100, 100), 0, accuracy: 2)
        XCTAssertEqual(animated.green(100, 100), 128, accuracy: 2)
        XCTAssertEqual(animated.blue(100, 100), 128, accuracy: 2)
    }

    func testAMissingColorEndRunsToTheModel() throws {
        let animated = try render(at: begin + 0.5) { root in
            let square = layer(CGRect(x: 90, y: 90, width: 20, height: 20), blue)
            let animation = LoomBasicAnimation(keyPath: "backgroundColor")
            animation.fromValue = red
            square.add(linear(animation), forKey: "color")
            root.addSublayer(square)
        }
        XCTAssertEqual(animated.red(100, 100), 128, accuracy: 2)
        XCTAssertEqual(animated.blue(100, 100), 128, accuracy: 2)
    }

    func testARemovedColorAnimationGivesBackTheModel() throws {
        let image = try render(at: begin + 0.5, { root in
            let square = layer(CGRect(x: 90, y: 90, width: 20, height: 20), green)
            square.add(basic("backgroundColor", red, blue), forKey: "color")
            square.add(basic("bounds.size.width", NSNumber(value: 20.0), NSNumber(value: 100.0)), forKey: "width")
            root.addSublayer(square)
        }, then: { root in
            root.sublayers![0].removeAllAnimations()
        })
        XCTAssertEqual(image.green(100, 100), 255, accuracy: 2)
        assertSpan(image.row(100, "G"), 90...109, within: 1)
    }
}
