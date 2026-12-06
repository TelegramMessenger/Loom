import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualContentsTests: PixelTestCase {
    private func picture(_ width: Int, _ height: Int, _ color: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) -> LoomCoreImage {
        var bytes: [UInt8] = []
        for y in 0 ..< height {
            for x in 0 ..< width {
                let (r, g, b, a) = color(x, y)
                bytes += [b, g, r, a]
            }
        }
        let info = LoomBitmapInfo(rawValue: LoomImageAlphaInfo.premultipliedFirst.rawValue | LoomBitmapInfo.byteOrder32Little.rawValue)
        return LoomCoreImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: LoomColorSpace(name: LoomColorSpace.sRGB)!, bitmapInfo: info, provider: LoomDataProvider(data: Data(bytes))!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    private func quadrants() -> LoomCoreImage {
        picture(8, 8) { x, y in
            switch (x < 4, y < 4) {
            case (true, true): return (255, 0, 0, 255)
            case (false, true): return (0, 255, 0, 255)
            case (true, false): return (0, 0, 255, 255)
            case (false, false): return (0, 0, 0, 0)
            }
        }
    }

    private func solid(_ width: Int, _ height: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) -> LoomCoreImage {
        picture(width, height) { _, _ in (r, g, b, 255) }
    }

    func testAnImageStretchesToFillTheBoundsRowZeroAtTheTop() throws {
        let image = try render { root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80))
            card.contents = quadrants()
            root.addSublayer(card)
        }
        XCTAssertEqual(image.name(55, 55), "R")
        XCTAssertEqual(image.name(105, 55), "G")
        XCTAssertEqual(image.name(55, 105), "B")
        XCTAssertEqual(image.name(105, 105), ".")
        assertSpan(image.row(45, "R"), 40...75, within: 6)
        assertSpan(image.column(45, "R"), 40...75, within: 6)
        XCTAssertEqual(image.name(35, 55), ".")
        XCTAssertEqual(image.name(125, 55), ".")
    }

    func testAspectFitsAndAspectFillOverflows() throws {
        let fit = try render { root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.contents = solid(8, 4, 255, 0, 0)
            card.contentsGravity = .resizeAspect
            root.addSublayer(card)
        }
        assertSpan(fit.column(80, "R"), 60...99)
        assertSpan(fit.row(80, "R"), 40...119)
        XCTAssertEqual(fit.name(80, 50), "G")
        let fill = try render { root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.contents = solid(8, 4, 255, 0, 0)
            card.contentsGravity = .resizeAspectFill
            root.addSublayer(card)
        }
        assertSpan(fill.row(80, "R"), 0...159)
        assertSpan(fill.column(80, "R"), 40...119)
        let clipped = try render { root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.contents = solid(8, 4, 255, 0, 0)
            card.contentsGravity = .resizeAspectFill
            card.masksToBounds = true
            root.addSublayer(card)
        }
        assertSpan(clipped.row(80, "R"), 40...119)
    }

    func testCenterDrawsAtThePixelSizeOverTheContentsScale() throws {
        let image = try render { root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.contents = solid(40, 20, 0, 0, 255)
            card.contentsGravity = .center
            card.contentsScale = 2
            root.addSublayer(card)
        }
        assertSpan(image.row(80, "B"), 70...89)
        assertSpan(image.column(80, "B"), 75...84)
    }

    private func placed(_ gravity: LoomCALayerContentsGravity) throws -> Image {
        try render { root in
            let card = layer(CGRect(x: 50, y: 50, width: 100, height: 100))
            card.contents = picture(40, 20) { _, y in y < 10 ? (255, 0, 0, 255) : (0, 0, 255, 255) }
            card.contentsGravity = gravity
            root.addSublayer(card)
        }
    }

    func testTopIsTheBoundsMaximumYAsOnTheMac() throws {
        let top = try placed(.top)
        assertSpan(top.column(100, "R"), 130...139)
        assertSpan(top.column(100, "B"), 140...149)
        assertSpan(top.row(135, "R"), 80...119)
        let bottom = try placed(.bottom)
        assertSpan(bottom.column(100, "R"), 50...59)
        assertSpan(bottom.column(100, "B"), 60...69)
    }

    func testTheSideAndCornerGravities() throws {
        let cases: [(LoomCALayerContentsGravity, ClosedRange<Int>, ClosedRange<Int>)] = [
            (.left, 50...89, 90...99), (.right, 110...149, 90...99),
            (.topLeft, 50...89, 130...139), (.topRight, 110...149, 130...139),
            (.bottomLeft, 50...89, 50...59), (.bottomRight, 110...149, 50...59),
        ]
        for (gravity, columns, redRows) in cases {
            let image = try placed(gravity)
            assertSpan(image.row(redRows.lowerBound + 2, "R"), columns)
            assertSpan(image.column(columns.lowerBound + 2, "R"), redRows)
        }
    }

    func testTheGravityFollowsANewSize() throws {
        let image = try render({ root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.contents = solid(8, 4, 255, 0, 0)
            card.contentsGravity = .resizeAspect
            root.addSublayer(card)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].bounds.size = CGSize(width: 120, height: 80)
        })
        assertSpan(image.column(100, "R"), 50...109)
    }

    func testTheContentsSitBetweenTheBackgroundAndTheSublayers() throws {
        let image = try render({ root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.cornerRadius = 8
            card.addSublayer(layer(CGRect(x: 10, y: 10, width: 20, height: 20), blue))
            card.borderWidth = 4
            card.borderColor = blue
            root.addSublayer(card)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].contents = self.picture(8, 8) { x, _ in x < 4 ? (255, 0, 0, 255) : (0, 0, 0, 0) }
        })
        XCTAssertEqual(image.name(70, 100), "R")
        XCTAssertEqual(image.name(100, 100), "G")
        XCTAssertEqual(image.name(60, 60), "B")
        XCTAssertEqual(image.name(42, 100), "B")
    }

    func testContentsCanBeReplacedAndRemoved() throws {
        let replaced = try render({ root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.contents = solid(4, 4, 255, 0, 0)
            root.addSublayer(card)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].contents = self.solid(4, 4, 0, 0, 255)
        })
        XCTAssertEqual(replaced.name(80, 80), "B")
        let removed = try render({ root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80), green)
            card.contents = solid(4, 4, 255, 0, 0)
            root.addSublayer(card)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].contents = nil
        })
        XCTAssertEqual(removed.name(80, 80), "G")
    }

    func testContentsKeepTheirPlaceUnderAShadow() throws {
        let image = try render { root in
            let card = layer(CGRect(x: 40, y: 40, width: 80, height: 80))
            card.contents = picture(8, 8) { x, _ in x < 4 ? (255, 0, 0, 255) : (0, 0, 0, 0) }
            card.shadowColor = blue
            card.shadowOpacity = 1
            card.shadowRadius = 0
            card.shadowOffset = CGSize(width: 0, height: 10)
            root.addSublayer(card)
        }
        XCTAssertEqual(image.name(60, 80), "R")
        XCTAssertEqual(image.name(100, 80), ".")
        assertSpan(image.column(60, "B"), 120...129)
    }
}
