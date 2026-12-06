import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualGradientTests: PixelTestCase {
    private func gradient(_ configure: (LoomCoreGradientLayer) -> Void = { _ in }) -> LoomCoreGradientLayer {
        let gradient = LoomCoreGradientLayer()
        gradient.frame = CGRect(x: 20, y: 20, width: 100, height: 100)
        gradient.colors = [red, blue]
        configure(gradient)
        return gradient
    }

    private func assertColor(_ image: Image, _ x: Int, _ y: Int, _ expected: (Int, Int, Int), within slack: Int = 4, file: StaticString = #filePath, line: UInt = #line) {
        let shown = (image.red(x, y), image.green(x, y), image.blue(x, y))
        let close = abs(shown.0 - expected.0) <= slack && abs(shown.1 - expected.1) <= slack && abs(shown.2 - expected.2) <= slack
        XCTAssertTrue(close, "(\(x), \(y)) is \(shown), not \(expected)", file: file, line: line)
    }

    func testAnAxialGradientRunsFromStartToEndInLayerSpace() throws {
        let image = try render { root in root.addSublayer(gradient()) }
        assertColor(image, 70, 20, (254, 0, 1))
        assertColor(image, 70, 45, (190, 0, 65))
        assertColor(image, 70, 70, (126, 0, 128))
        assertColor(image, 70, 119, (2, 0, 254))
        assertColor(image, 20, 70, (126, 0, 128))
        assertColor(image, 119, 70, (126, 0, 128))
        XCTAssertEqual(image.name(70, 120), ".")
    }

    func testADiagonalAxisIsPerpendicularToItsLines() throws {
        let image = try render { root in
            root.addSublayer(gradient {
                $0.startPoint = .zero
                $0.endPoint = CGPoint(x: 1, y: 1)
            })
        }
        assertColor(image, 20, 20, (254, 0, 2))
        assertColor(image, 117, 21, (129, 0, 126))
        assertColor(image, 21, 117, (129, 0, 126))
        assertColor(image, 119, 119, (1, 0, 254))
    }

    func testLocationsHoldTheEndColours() throws {
        let image = try render { root in
            root.addSublayer(gradient {
                $0.locations = [0.25, 0.75]
            })
        }
        assertColor(image, 70, 30, (255, 0, 0))
        assertColor(image, 70, 70, (124, 0, 129))
        assertColor(image, 70, 110, (0, 0, 255))
    }

    func testAMissingLocationIsTheEnd() throws {
        let image = try render { root in
            root.addSublayer(gradient {
                $0.colors = [self.red, self.green, self.blue]
                $0.locations = [0, 0.2]
            })
        }
        assertColor(image, 70, 45, (0, 238, 18))
        assertColor(image, 70, 70, (0, 157, 96))
        assertColor(image, 70, 119, (0, 1, 253))
    }

    func testColoursBlendWithStraightAlphaOverTheBackground() throws {
        let image = try render { root in
            root.addSublayer(gradient {
                $0.backgroundColor = self.green
                $0.colors = [LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 0), self.blue]
            })
        }
        assertColor(image, 70, 20, (1, 254, 0))
        assertColor(image, 70, 70, (64, 126, 65))
        assertColor(image, 70, 119, (2, 1, 252))
    }

    func testOneColourDrawsBlack() throws {
        let image = try render { root in
            root.addSublayer(gradient {
                $0.backgroundColor = self.green
                $0.colors = [self.red]
            })
        }
        assertColor(image, 70, 70, (0, 0, 0))
        assertColor(image, 21, 21, (0, 0, 0))
    }

    func testARadialGradientTakesItsRadiiFromTheEndPoint() throws {
        let circle = try render { root in
            root.addSublayer(gradient {
                $0.type = .radial
                $0.startPoint = CGPoint(x: 0.5, y: 0.5)
                $0.endPoint = CGPoint(x: 1, y: 1)
            })
        }
        assertColor(circle, 70, 70, (251, 0, 3))
        assertColor(circle, 45, 70, (130, 0, 125))
        assertColor(circle, 70, 95, (125, 0, 130))
        assertColor(circle, 20, 20, (1, 0, 255))
        let ellipse = try render { root in
            root.addSublayer(gradient {
                $0.type = .radial
                $0.startPoint = CGPoint(x: 0.5, y: 0.5)
                $0.endPoint = CGPoint(x: 1, y: 0.75)
            })
        }
        assertColor(ellipse, 45, 70, (130, 0, 125))
        assertColor(ellipse, 70, 45, (5, 1, 250))
        assertColor(ellipse, 70, 110, (0, 0, 255))
    }

    func testCornersRoundTheGradientWithoutMasking() throws {
        let image = try render { root in
            root.addSublayer(gradient { $0.cornerRadius = 30 })
        }
        XCTAssertEqual(image.name(21, 21), ".")
        XCTAssertEqual(image.name(118, 118), ".")
        assertColor(image, 31, 70, (127, 0, 129))
        assertColor(image, 70, 21, (251, 0, 4))
    }

    func testTheBorderStaysAboveTheGradient() throws {
        let image = try render { root in
            root.addSublayer(gradient {
                $0.cornerRadius = 30
                $0.borderWidth = 6
                $0.borderColor = self.green
            })
        }
        assertColor(image, 70, 21, (0, 255, 0))
        assertColor(image, 70, 30, (228, 0, 26))
        assertColor(image, 119, 70, (0, 255, 0))
    }

    func testChangingTheTypeAndClearingTheColours() throws {
        let radial = try render({ root in root.addSublayer(gradient()) }, then: { root in
            LoomTransaction.setDisableActions(true)
            let layer = root.sublayers![0] as! LoomCoreGradientLayer
            layer.type = .radial
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 1)
        })
        assertColor(radial, 70, 70, (251, 0, 3))
        assertColor(radial, 20, 20, (1, 0, 255))
        let cleared = try render({ root in root.addSublayer(gradient { $0.backgroundColor = self.green }) }, then: { root in
            LoomTransaction.setDisableActions(true)
            (root.sublayers![0] as! LoomCoreGradientLayer).colors = nil
        })
        assertColor(cleared, 70, 70, (0, 255, 0))
    }

    private func conic(_ configure: (LoomCoreGradientLayer) -> Void) -> LoomCoreGradientLayer {
        gradient {
            $0.frame = CGRect(x: 20, y: 20, width: 160, height: 80)
            $0.type = .conic
            $0.startPoint = CGPoint(x: 0.5, y: 0.5)
            $0.endPoint = CGPoint(x: 1, y: 0.5)
            configure($0)
        }
    }

    func testAConicGradientTurnsInTheUnitSquare() throws {
        let image = try render { root in root.addSublayer(conic { _ in }) }
        assertColor(image, 120, 80, (210, 0, 45))
        assertColor(image, 100, 90, (191, 1, 63))
        assertColor(image, 80, 80, (173, 0, 82))
        assertColor(image, 70, 60, (129, 0, 126))
        assertColor(image, 80, 40, (83, 0, 172))
        assertColor(image, 100, 30, (64, 0, 191))
        assertColor(image, 120, 40, (44, 0, 211))
        assertColor(image, 160, 95, (220, 0, 36))
        assertColor(image, 21, 21, (96, 0, 158))
        assertColor(image, 130, 58, (1, 0, 253), within: 8)
        assertColor(image, 130, 62, (251, 0, 4), within: 8)
        XCTAssertEqual(image.name(100, 101), ".")
        XCTAssertEqual(image.name(181, 60), ".")
    }

    func testAConicGradientStartsTowardsTheEndPoint() throws {
        let diagonal = try render { root in root.addSublayer(conic { $0.endPoint = CGPoint(x: 1, y: 1) }) }
        assertColor(diagonal, 130, 60, (30, 0, 224))
        assertColor(diagonal, 120, 80, (241, 0, 13))
        assertColor(diagonal, 21, 21, (128, 0, 127))
        assertColor(diagonal, 160, 95, (252, 0, 4))
        let moved = try render { root in
            root.addSublayer(conic {
                $0.startPoint = CGPoint(x: 0.25, y: 0.5)
                $0.endPoint = CGPoint(x: 0.25, y: 0)
            })
        }
        assertColor(moved, 21, 21, (19, 0, 236))
        assertColor(moved, 80, 40, (236, 0, 19))
        assertColor(moved, 120, 40, (215, 0, 41))
        assertColor(moved, 160, 95, (167, 0, 89))
    }

    func testAConicGradientTakesLocationsAndMoreColours() throws {
        let located = try render { root in root.addSublayer(conic { $0.locations = [0.25, 0.75] }) }
        assertColor(located, 120, 80, (255, 0, 0))
        assertColor(located, 80, 80, (219, 0, 36))
        assertColor(located, 70, 60, (130, 0, 125))
        assertColor(located, 80, 40, (38, 0, 217))
        assertColor(located, 100, 30, (1, 0, 255))
        let three = try render { root in root.addSublayer(conic { $0.colors = [self.red, self.green, self.blue] }) }
        assertColor(three, 100, 90, (128, 128, 0))
        assertColor(three, 70, 60, (3, 252, 0))
        assertColor(three, 100, 30, (0, 127, 128))
        assertColor(three, 120, 80, (165, 90, 0))
    }

    func testAConicGradientRoundsAndTurnsBackIntoAnAxialOne() throws {
        let rounded = try render { root in root.addSublayer(conic { $0.cornerRadius = 30 }) }
        XCTAssertEqual(rounded.name(21, 21), ".")
        assertColor(rounded, 100, 30, (64, 0, 191))
        let axial = try render({ root in root.addSublayer(conic { _ in }) }, then: { root in
            LoomTransaction.setDisableActions(true)
            let layer = root.sublayers![0] as! LoomCoreGradientLayer
            layer.frame = CGRect(x: 20, y: 20, width: 100, height: 100)
            layer.type = .axial
            layer.startPoint = CGPoint(x: 0.5, y: 0)
            layer.endPoint = CGPoint(x: 0.5, y: 1)
        })
        assertColor(axial, 70, 20, (254, 0, 1))
        assertColor(axial, 70, 70, (126, 0, 128))
        XCTAssertEqual(axial.name(150, 60), ".")
    }

    func testTheGradientFollowsTheShadowedBody() throws {
        let image = try render { root in
            root.addSublayer(gradient {
                $0.shadowColor = self.green
                $0.shadowOpacity = 1
                $0.shadowRadius = 0
                $0.shadowOffset = CGSize(width: 0, height: 10)
            })
        }
        assertColor(image, 70, 70, (126, 0, 128))
        assertColor(image, 70, 125, (0, 255, 0))
    }
}
