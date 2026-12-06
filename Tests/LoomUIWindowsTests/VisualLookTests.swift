import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualLookTests: PixelTestCase {
    private func card(radius: CGFloat = 20, masks: Bool = false, _ configure: (LoomCoreLayer) -> Void = { _ in }) -> LoomCoreLayer {
        let card = layer(CGRect(x: 40, y: 40, width: 120, height: 80), red)
        card.cornerRadius = radius
        card.masksToBounds = masks
        configure(card)
        return card
    }

    private func corner(_ radius: CGFloat, _ inset: CGFloat) -> Int {
        let dy = radius - inset - 0.5
        return Int((radius - (radius * radius - dy * dy).squareRoot()).rounded())
    }

    func testARoundedBackgroundLeavesItsSublayersUnclipped() throws {
        let image = try render { root in
            let card = card()
            card.addSublayer(layer(CGRect(x: -10, y: 30, width: 20, height: 20), green))
            root.addSublayer(card)
        }
        XCTAssertEqual(image.name(41, 41), ".")
        assertSpan(image.row(41, "R"), (40 + corner(20, 1))...(159 - corner(20, 1)), within: 1)
        assertSpan(image.row(100, "R"), 40...159)
        assertSpan(image.row(80, "G"), 30...49)
    }

    func testMasksToBoundsClipsSublayersToTheRoundedCorners() throws {
        let image = try render { root in
            let card = card(masks: true)
            card.addSublayer(layer(CGRect(x: -10, y: 30, width: 20, height: 20), green))
            card.addSublayer(layer(CGRect(x: 0, y: 0, width: 30, height: 10), blue))
            root.addSublayer(card)
        }
        assertSpan(image.row(80, "G"), 40...49)
        assertSpan(image.row(41, "B"), (40 + corner(20, 1))...69, within: 1)
        XCTAssertEqual(image.name(41, 41), ".")
    }

    func testMaskedCornersRoundOnlyTheirCorners() throws {
        let image = try render { root in
            root.addSublayer(card(masks: true) { $0.maskedCorners = [.layerMaxXMinYCorner] })
        }
        assertSpan(image.row(41, "R"), 40...(159 - corner(20, 1)), within: 1)
        assertSpan(image.row(118, "R"), 40...159)
        XCTAssertEqual(image.name(158, 41), ".")
        XCTAssertEqual(image.name(41, 41), "R")
    }

    func testABorderDrawsInsideTheBoundsAboveTheSublayers() throws {
        let image = try render { root in
            let card = card(radius: 0) {
                $0.borderWidth = 6
                $0.borderColor = self.blue
            }
            card.addSublayer(layer(CGRect(x: 0, y: 0, width: 120, height: 40), green))
            root.addSublayer(card)
        }
        assertSpan(image.row(60, "B"), 40...159)
        assertSpan(image.row(60, "G"), 46...153)
        assertSpan(image.row(100, "R"), 46...153)
        assertSpan(image.column(100, "B"), 40...119)
        XCTAssertEqual(image.name(40, 40), "B")
        XCTAssertEqual(image.name(39, 80), ".")
    }

    func testARoundedBorderFollowsTheCorner() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.borderWidth = 6
                $0.borderColor = self.blue
            })
        }
        func at(_ distance: CGFloat) -> Character {
            let offset = Int((20 - distance / 2.squareRoot()).rounded())
            return image.name(40 + offset, 40 + offset)
        }
        XCTAssertEqual(at(23), ".")
        XCTAssertEqual(at(17), "B")
        XCTAssertEqual(at(9), "R")
        assertSpan(image.row(41, "B"), (40 + corner(20, 1))...(159 - corner(20, 1)), within: 1)
    }

    func testABorderOnSomeCornersRoundsOnlyThose() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.maskedCorners = [.layerMaxXMinYCorner]
                $0.borderWidth = 6
                $0.borderColor = self.blue
            })
        }
        XCTAssertEqual(image.name(41, 41), "B")
        XCTAssertEqual(image.name(41, 118), "B")
        XCTAssertEqual(image.name(158, 118), "B")
        XCTAssertEqual(image.name(158, 41), ".")
        assertSpan(image.row(41, "B"), 40...(159 - corner(20, 1)), within: 1)
        assertSpan(image.row(80, "R"), 46...153)
    }

    func testARadiusLargerThanHalfTheSizeMakesACapsule() throws {
        let image = try render { root in
            root.addSublayer(card(radius: 200))
        }
        assertSpan(image.row(80, "R"), 40...159)
        assertSpan(image.row(41, "R"), (40 + corner(40, 1))...(159 - corner(40, 1)), within: 1)
        assertSpan(image.column(100, "R"), 40...119)
    }

    func testTheLookFollowsItsChanges() throws {
        let image = try render({ root in
            let card = card {
                $0.borderWidth = 6
                $0.borderColor = self.blue
            }
            card.addSublayer(layer(CGRect(x: 10, y: 10, width: 20, height: 20), green))
            root.addSublayer(card)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            let card = root.sublayers![0]
            card.cornerRadius = 0
            card.borderColor = self.green
            card.bounds.size = CGSize(width: 100, height: 60)
        })
        XCTAssertEqual(image.name(50, 50), "G")
        assertSpan(image.row(52, "G"), 50...149)
        assertSpan(image.row(80, "R"), 56...143)
    }
}
