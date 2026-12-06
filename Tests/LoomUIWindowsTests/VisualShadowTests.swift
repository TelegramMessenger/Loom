import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualShadowTests: PixelTestCase {
    private func card(_ configure: (LoomCoreLayer) -> Void = { _ in }) -> LoomCoreLayer {
        let card = layer(CGRect(x: 40, y: 40, width: 60, height: 80), red)
        card.shadowColor = blue
        card.shadowOpacity = 1
        card.shadowRadius = 0
        card.shadowOffset = CGSize(width: 0, height: 10)
        configure(card)
        return card
    }

    private func coverage(_ image: Image, _ x: Int, _ y: Int) -> Double {
        Double(image.blue(x, y)) / 255
    }

    func testAPositiveHeightMovesTheShadowDown() throws {
        let image = try render { root in root.addSublayer(card()) }
        assertSpan(image.column(70, "R"), 40...119)
        assertSpan(image.column(70, "B"), 120...129)
        assertSpan(image.row(125, "B"), 40...99)
        XCTAssertEqual(image.name(70, 35), ".")
    }

    func testTheBlurFollowsCoreAnimationsProfile() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.shadowRadius = 10
                $0.shadowOffset = .zero
            })
        }
        for (x, expected) in [(100, 0.478), (105, 0.282), (110, 0.137), (115, 0.055)] {
            XCTAssertEqual(coverage(image, x, 80), expected, accuracy: 0.05, "x \(x)")
        }
        XCTAssertEqual(coverage(image, 130, 80), 0, accuracy: 0.02)
    }

    func testOpacityAndColorScaleTheShadow() throws {
        let image = try render { root in root.addSublayer(card { $0.shadowOpacity = 0.5 }) }
        XCTAssertEqual(image.blue(70, 125), 128, accuracy: 3)
        XCTAssertEqual(image.red(70, 125), 0, accuracy: 3)
    }

    func testTheShadowFollowsSublayersThatSpillOut() throws {
        let image = try render { root in
            let card = card { $0.shadowOffset = CGSize(width: 10, height: 0) }
            card.addSublayer(layer(CGRect(x: -30, y: 10, width: 20, height: 20), green))
            root.addSublayer(card)
        }
        assertSpan(image.row(60, "G"), 10...29)
        XCTAssertEqual(image.name(35, 60), "B")
        XCTAssertEqual(image.name(9, 60), ".")
        assertSpan(image.row(100, "B"), 100...109)
    }

    func testTheMarginFollowsADescendantMovedOutLater() throws {
        let image = try render({ root in
            let card = card { $0.shadowOffset = CGSize(width: 10, height: 0) }
            let holder = layer(CGRect(x: 0, y: 0, width: 60, height: 80))
            holder.addSublayer(layer(CGRect(x: 10, y: 10, width: 20, height: 20), green))
            card.addSublayer(holder)
            root.addSublayer(card)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].sublayers![0].sublayers![0].frame = CGRect(x: -30, y: 10, width: 20, height: 20)
        })
        assertSpan(image.row(60, "G"), 10...29)
        XCTAssertEqual(image.name(35, 60), "B")
    }

    func testMasksToBoundsClipsTheContentButNotTheShadow() throws {
        let image = try render { root in
            let card = card { $0.masksToBounds = true }
            card.addSublayer(layer(CGRect(x: -30, y: 10, width: 20, height: 20), green))
            card.addSublayer(layer(CGRect(x: 40, y: 70, width: 40, height: 40), green))
            root.addSublayer(card)
        }
        XCTAssertNil(image.row(60, "G"))
        XCTAssertNil(image.row(65, "B"))
        XCTAssertNil(image.column(110, "B"))
        assertSpan(image.column(70, "B"), 120...129)
        assertSpan(image.column(90, "G"), 110...119)
    }

    func testARoundedBorderedCardKeepsItsLookUnderAShadow() throws {
        let image = try render { root in
            root.addSublayer(card {
                $0.cornerRadius = 20
                $0.borderWidth = 6
                $0.borderColor = self.green
            })
        }
        XCTAssertEqual(image.name(41, 41), ".")
        XCTAssertEqual(image.name(42, 80), "G")
        XCTAssertEqual(image.name(70, 80), "R")
        assertSpan(image.column(70, "B"), 120...129)
    }

    private func rect(_ r: CGRect) -> LoomMutablePath {
        let path = LoomMutablePath()
        path.addRect(r)
        return path
    }

    func testAShadowPathReplacesTheContentsShape() throws {
        let image = try render { root in
            let card = card {
                $0.shadowOffset = .zero
                $0.shadowPath = self.rect(CGRect(x: -20, y: 80, width: 40, height: 20))
            }
            card.addSublayer(layer(CGRect(x: 70, y: 10, width: 20, height: 20), green))
            root.addSublayer(card)
        }
        assertSpan(image.row(130, "B"), 20...59)
        assertSpan(image.column(30, "B"), 120...139)
        XCTAssertNil(image.column(120, "B"))
        XCTAssertNil(image.row(100, "B"))
    }

    func testAShadowPathIsInTheBoundsSpace() throws {
        let image = try render { root in
            let card = card {
                $0.bounds.origin = CGPoint(x: 10, y: 10)
                $0.shadowOffset = .zero
                $0.shadowPath = self.rect(CGRect(x: 10, y: 90, width: 60, height: 20))
            }
            root.addSublayer(card)
        }
        assertSpan(image.column(70, "B"), 120...139)
    }

    func testAShadowPathCanBeCleared() throws {
        let image = try render({ root in
            root.addSublayer(card { $0.shadowPath = self.rect(CGRect(x: 0, y: 0, width: 10, height: 10)) })
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].shadowPath = nil
        })
        assertSpan(image.column(70, "B"), 120...129)
        assertSpan(image.row(125, "B"), 40...99)
    }

    func testTurningTheShadowOffGivesBackThePlainLayer() throws {
        let image = try render({ root in
            let card = card { $0.cornerRadius = 10 }
            card.addSublayer(layer(CGRect(x: 10, y: 10, width: 20, height: 20), green))
            root.addSublayer(card)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].shadowOpacity = 0
        })
        XCTAssertNil(image.column(70, "B"))
        assertSpan(image.row(60, "G"), 50...69)
        assertSpan(image.row(100, "R"), 40...99)
        XCTAssertEqual(image.name(40, 40), ".")
    }
}
