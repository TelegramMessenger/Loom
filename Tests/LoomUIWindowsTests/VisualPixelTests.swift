import Foundation
import XCTest
import LoomGeometry
import LoomGraphics
@testable import LoomUICore
@testable import LoomUIWindows
import UWP

final class VisualPixelTests: XCTestCase {
    private static let thread = try! LoomCompositionThread()
    private let red = LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let green = LoomCoreColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private let blue = LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        savedSchedule = LoomTransaction.schedule
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
    }

    override func tearDown() {
        drain()
        LoomTransaction.schedule = savedSchedule!
        super.tearDown()
    }

    private func drain() {
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
    }

    private struct Image {
        let pixels: [UInt32]

        func name(_ x: Int, _ y: Int) -> Character {
            let p = pixels[y * 200 + x]
            let r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255
            if r > 200 && g < 60 && b < 60 { return "R" }
            if g > 200 && r < 60 && b < 60 { return "G" }
            if b > 200 && r < 60 && g < 60 { return "B" }
            return "."
        }

        func row(_ y: Int, _ color: Character) -> ClosedRange<Int>? {
            span((0..<200).map { name($0, y) }, color)
        }

        func column(_ x: Int, _ color: Character) -> ClosedRange<Int>? {
            span((0..<200).map { name(x, $0) }, color)
        }

        private func span(_ line: [Character], _ color: Character) -> ClosedRange<Int>? {
            guard let first = line.firstIndex(of: color), let last = line.lastIndex(of: color) else { return nil }
            return first...last
        }
    }

    private func layer(_ frame: CGRect, _ color: LoomCoreColor? = nil) -> LoomCoreLayer {
        let layer = LoomCoreLayer()
        layer.frame = frame
        layer.backgroundColor = color
        return layer
    }

    private func render(_ build: (LoomCoreLayer) -> Void) throws -> Image {
        let root = layer(CGRect(x: 0, y: 0, width: 200, height: 200), LoomCoreColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        build(root)
        let host = LoomVisualHost(root: root, thread: Self.thread)
        LoomTransaction.flush()
        drain()
        let pixels = try VisualCapture.capture(host.visual, 2000)
        XCTAssertEqual(pixels.count, 200 * 200)
        return Image(pixels: pixels.count == 200 * 200 ? pixels : Array(repeating: 0, count: 200 * 200))
    }

    private func assertSpan(_ span: ClosedRange<Int>?, _ expected: ClosedRange<Int>, within slack: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        guard let span else { return XCTFail("no pixels where \(expected) was expected", file: file, line: line) }
        XCTAssertLessThanOrEqual(abs(span.lowerBound - expected.lowerBound), slack, "\(span) against \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(span.upperBound - expected.upperBound), slack, "\(span) against \(expected)", file: file, line: line)
    }

    private func turned(_ angle: CGFloat) -> LoomTransform3D {
        LoomTransform3D(rotationAngle: angle, x: 0, y: 1, z: 0)
    }

    private func perspective(_ distance: CGFloat) -> LoomTransform3D {
        var m = LoomTransform3D.identity
        m.m34 = -1 / distance
        return m
    }

    func testAPerspectiveInTheParentsOwnTransformSeesAFlattenedChild() throws {
        let image = try render { root in
            let parent = layer(root.bounds)
            parent.transform = perspective(150)
            let child = layer(CGRect(x: 50, y: 50, width: 100, height: 100), red)
            child.transform = turned(.pi / 3)
            parent.addSublayer(child)
            root.addSublayer(parent)
        }
        assertSpan(image.row(100, "R"), 75...124)
        assertSpan(image.column(90, "R"), 50...149)
        assertSpan(image.column(110, "R"), 50...149)
    }

    func testAPerspectiveInTheSublayerTransformReachesTheChildsDepth() throws {
        let image = try render { root in
            let parent = layer(root.bounds)
            parent.sublayerTransform = perspective(150)
            let child = layer(CGRect(x: 50, y: 50, width: 100, height: 100), red)
            child.transform = turned(.pi / 3)
            parent.addSublayer(child)
            root.addSublayer(parent)
        }
        assertSpan(image.row(100, "R"), 65...118, within: 1)
        assertSpan(image.column(70, "R"), 33...166, within: 1)
        assertSpan(image.column(90, "R"), 45...154, within: 1)
        assertSpan(image.column(110, "R"), 57...142, within: 1)
    }

    func testSiblingsDrawInDepthOrder() throws {
        let raised = try render { root in
            let first = layer(CGRect(x: 20, y: 20, width: 100, height: 100), red)
            first.zPosition = 50
            root.addSublayer(first)
            root.addSublayer(layer(CGRect(x: 80, y: 80, width: 100, height: 100), green))
        }
        assertSpan(raised.row(100, "R"), 20...119)
        assertSpan(raised.row(100, "G"), 120...179)
        let level = try render { root in
            let first = layer(CGRect(x: 20, y: 20, width: 100, height: 100), red)
            first.zPosition = 50
            let second = layer(CGRect(x: 80, y: 80, width: 100, height: 100), green)
            second.zPosition = 50
            root.sublayers = [first, second]
        }
        assertSpan(level.row(100, "R"), 20...79)
        assertSpan(level.row(100, "G"), 80...179)
        let translated = try render { root in
            let first = layer(CGRect(x: 20, y: 20, width: 100, height: 100), red)
            first.transform = LoomTransform3D(translationX: 0, y: 0, z: 50)
            root.addSublayer(first)
            root.addSublayer(layer(CGRect(x: 80, y: 80, width: 100, height: 100), green))
        }
        assertSpan(translated.row(100, "R"), 20...119)
        assertSpan(translated.row(100, "G"), 120...179)
    }

    func testDepthDoesNotEscapeAFlatteningParent() throws {
        let image = try render { root in
            let first = layer(CGRect(x: 20, y: 20, width: 100, height: 100))
            let raised = layer(first.bounds, red)
            raised.zPosition = 100
            first.addSublayer(raised)
            root.addSublayer(first)
            root.addSublayer(layer(CGRect(x: 80, y: 80, width: 100, height: 100), green))
        }
        assertSpan(image.row(100, "R"), 20...79)
        assertSpan(image.row(100, "G"), 80...179)
    }

    func testAFlippedParentPlacesItsChildFromTheBottom() throws {
        let image = try render { root in
            let parent = layer(root.bounds)
            parent.isGeometryFlipped = true
            parent.addSublayer(layer(CGRect(x: 10, y: 10, width: 50, height: 20), red))
            root.addSublayer(parent)
        }
        assertSpan(image.column(30, "R"), 170...189)
        assertSpan(image.row(180, "R"), 10...59)
    }

    func testATransformTurnsAboutTheAnchorPoint() throws {
        let image = try render { root in
            let child = LoomCoreLayer()
            child.anchorPoint = .zero
            child.frame = CGRect(x: 20, y: 30, width: 40, height: 20)
            child.backgroundColor = red
            child.transform = LoomTransform3D(scaleX: 2, y: 3, z: 1)
            root.addSublayer(child)
        }
        assertSpan(image.row(50, "R"), 20...99)
        assertSpan(image.column(50, "R"), 30...89)
    }

    func testCrossingPlanesAreNotSplit() throws {
        let image = try render { root in
            let parent = layer(root.bounds)
            parent.sublayerTransform = perspective(300)
            let first = layer(CGRect(x: 40, y: 70, width: 120, height: 60), red)
            first.transform = turned(0.5)
            let second = layer(CGRect(x: 40, y: 70, width: 120, height: 60), blue)
            second.transform = turned(-0.5)
            parent.sublayers = [first, second]
            root.addSublayer(parent)
        }
        assertSpan(image.row(100, "R"), 42...51, within: 1)
        assertSpan(image.row(100, "B"), 52...157, within: 1)
    }
}
