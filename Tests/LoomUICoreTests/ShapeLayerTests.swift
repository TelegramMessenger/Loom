import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

final class ShapeLayerTests: XCTestCase {
    private func components(_ color: LoomCGColor?) -> [Double]? {
        LoomPresented.color(color).map { [$0.red, $0.green, $0.blue, $0.alpha] }
    }

    func testTheDefaultsAreCoreAnimations() {
        let shape = LoomCAShapeLayer()
        XCTAssertNil(shape.path)
        XCTAssertEqual(components(shape.fillColor), [0, 0, 0, 1])
        XCTAssertNil(shape.strokeColor)
        XCTAssertEqual(shape.lineWidth, 1)
        XCTAssertEqual(shape.miterLimit, 10)
        XCTAssertEqual(shape.lineCap.rawValue, "butt")
        XCTAssertEqual(shape.lineJoin.rawValue, "miter")
        XCTAssertEqual(shape.strokeStart, 0)
        XCTAssertEqual(shape.strokeEnd, 1)
        XCTAssertEqual(shape.lineDashPhase, 0)
        XCTAssertNil(shape.lineDashPattern)
        XCTAssertEqual(shape.fillRule.rawValue, "non-zero")
        XCTAssertEqual(LoomCAShapeLayerFillRule.evenOdd.rawValue, "even-odd")
    }

    func testInitLayerCopiesNothing() {
        let shape = LoomCAShapeLayer()
        shape.bounds = CGRect(x: 0, y: 0, width: 30, height: 40)
        shape.opacity = 0.5
        shape.lineWidth = 3
        shape.strokeEnd = 0.5
        shape.lineDashPattern = [4, 2]
        shape.fillRule = .evenOdd
        let copy = LoomCAShapeLayer(layer: shape)
        XCTAssertEqual(copy.bounds, .zero)
        XCTAssertEqual(copy.opacity, 1)
        XCTAssertEqual(copy.lineWidth, 1)
        XCTAssertEqual(copy.strokeEnd, 1)
        XCTAssertNil(copy.lineDashPattern)
        XCTAssertEqual(copy.fillRule.rawValue, "non-zero")
    }

    #if !canImport(QuartzCore)
    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?
    private var savedNow: (() -> Double)?
    private var clock = 100.0
    private var roots: [LoomCoreLayer] = []

    override func setUp() {
        super.setUp()
        savedSchedule = LoomTransaction.schedule
        savedNow = LoomTransaction.now
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
        LoomTransaction.now = { [unowned self] in clock }
    }

    override func tearDown() {
        LoomCoreLayer.advanceAnimations(to: .infinity)
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
        LoomTransaction.schedule = savedSchedule!
        LoomTransaction.now = savedNow!
        roots = []
        super.tearDown()
    }

    private func presented() -> LoomCoreShapeLayer {
        let root = LoomCoreLayer()
        root.isHostRoot = true
        roots.append(root)
        let shape = LoomCoreShapeLayer()
        root.addSublayer(shape)
        LoomTransaction.flush()
        return shape
    }

    private func quiet(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    private let red = LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let blue = LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    func testEachKeyAnswersAsCoreAnimationDoes() throws {
        let detached = LoomCoreShapeLayer()
        for key in ["fillColor", "lineWidth", "strokeEnd"] {
            XCTAssertNil(detached.action(forKey: key), key)
        }
        let shape = presented()
        quiet {
            shape.strokeColor = red
            shape.lineWidth = 3
        }
        XCTAssertEqual(components((shape.action(forKey: "fillColor") as? LoomBasicAnimation)?.fromValue as? LoomCoreColor), [0, 0, 0, 1])
        XCTAssertEqual(components((shape.action(forKey: "strokeColor") as? LoomBasicAnimation)?.fromValue as? LoomCoreColor), [1, 0, 0, 1])
        let numbers: [(String, Double)] = [("lineWidth", 3), ("miterLimit", 10), ("strokeStart", 0), ("strokeEnd", 1), ("lineDashPhase", 0)]
        for (key, from) in numbers {
            let action = try XCTUnwrap(shape.action(forKey: key) as? LoomBasicAnimation, key)
            XCTAssertEqual(action.keyPath, key)
            XCTAssertEqual((action.fromValue as? NSNumber)?.doubleValue, from, key)
            XCTAssertNil(action.toValue, key)
        }
        for key in ["path", "lineCap", "lineJoin", "lineDashPattern", "fillRule"] {
            XCTAssertNil(shape.action(forKey: key), key)
        }
        XCTAssertNotNil(shape.action(forKey: "cornerRadius"))
    }

    func testAChangeAnimatesAndIsPresented() throws {
        let shape = presented()
        quiet { shape.strokeColor = red }
        LoomTransaction.begin()
        LoomTransaction.setAnimationDuration(1)
        LoomTransaction.setAnimationTimingFunction(LoomMediaTimingFunction(name: .linear))
        shape.strokeColor = blue
        shape.strokeEnd = 0.5
        shape.lineWidth = 5
        shape.lineCap = .round
        LoomTransaction.commit()
        XCTAssertEqual(Set(shape.animationKeys() ?? []), ["strokeColor", "strokeEnd", "lineWidth"])
        clock = 100.5
        let shown = try XCTUnwrap(shape.presentation())
        let color = try XCTUnwrap(components(shown.strokeColor))
        XCTAssertEqual(color[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(color[2], 0.5, accuracy: 1e-9)
        XCTAssertEqual(shown.strokeEnd, 0.75, accuracy: 1e-9)
        XCTAssertEqual(shown.lineWidth, 3, accuracy: 1e-9)
        XCTAssertEqual(shown.lineCap, .round)
        XCTAssertTrue(shown.fillColor === shape.fillColor)
        XCTAssertEqual(shown.bounds, shape.bounds)
        clock = 102
        let ended = try XCTUnwrap(shape.presentation())
        XCTAssertEqual(ended.strokeEnd, 0.5)
        XCTAssertEqual(ended.lineWidth, 5)
    }

    private final class Listener: LoomLayerBacking {
        var heard: [LoomLayerChanges] = []
        func layerDidCommit(_ layer: LoomCoreLayer, changes: LoomLayerChanges) { heard.append(changes) }
    }

    func testTheBackingHearsAShapeChange() {
        let shape = presented()
        let listener = Listener()
        shape.bind(listener)
        quiet { shape.path = LoomPath(rect: CGRect(x: 0, y: 0, width: 4, height: 4), transform: nil) }
        quiet { shape.fillRule = .evenOdd }
        XCTAssertEqual(listener.heard, [.shape, .shape])
        quiet { shape.fillRule = .evenOdd }
        XCTAssertEqual(listener.heard.count, 2)
    }
    #endif
}
