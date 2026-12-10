import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

final class LayerLookTests: XCTestCase {
    private func components(_ color: LoomCGColor?) -> [Double]? {
        LoomPresented.color(color).map { [$0.red, $0.green, $0.blue, $0.alpha] }
    }

    func testTheDefaultsAreCoreAnimations() {
        let layer = LoomCALayer()
        XCTAssertNil(layer.backgroundColor)
        XCTAssertEqual(layer.borderWidth, 0)
        XCTAssertEqual(components(layer.borderColor), [0, 0, 0, 1])
        XCTAssertEqual(layer.cornerRadius, 0)
        XCTAssertEqual(layer.maskedCorners.rawValue, 15)
        XCTAssertEqual(layer.cornerCurve.rawValue, "circular")
        XCTAssertEqual(components(layer.shadowColor), [0, 0, 0, 1])
        XCTAssertEqual(layer.shadowOpacity, 0)
        XCTAssertEqual(layer.shadowRadius, 3)
        XCTAssertEqual(layer.shadowOffset, CGSize(width: 0, height: -3))
        XCTAssertNil(layer.shadowPath)
        XCTAssertNil(layer.contents)
        XCTAssertEqual(layer.contentsGravity.rawValue, "resize")
        XCTAssertEqual(layer.contentsScale, 1)
        XCTAssertEqual(layer.contentsRect, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(layer.contentsCenter, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(layer.minificationFilter.rawValue, "linear")
        XCTAssertEqual(layer.magnificationFilter.rawValue, "linear")
        XCTAssertEqual(layer.minificationFilterBias, 0)
        XCTAssertTrue(layer.allowsGroupOpacity)
        XCTAssertTrue(layer.allowsEdgeAntialiasing)
        XCTAssertEqual(layer.edgeAntialiasingMask.rawValue, 15)
        XCTAssertFalse(layer.isOpaque)
        XCTAssertFalse(layer.shouldRasterize)
        XCTAssertEqual(layer.rasterizationScale, 1)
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

    private func presented() -> LoomCoreLayer {
        let root = LoomCoreLayer()
        root.isHostRoot = true
        roots.append(root)
        let layer = LoomCoreLayer()
        root.addSublayer(layer)
        LoomTransaction.flush()
        return layer
    }

    private func quiet(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    private let red = LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let blue = LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    func testEachLookKeyAnswersAsCoreAnimationDoes() throws {
        let layer = presented()
        quiet {
            layer.cornerRadius = 4
            layer.shadowOffset = CGSize(width: 1, height: 2)
        }
        let corner = try XCTUnwrap(layer.action(forKey: "cornerRadius") as? LoomBasicAnimation)
        XCTAssertEqual((corner.fromValue as? NSNumber)?.doubleValue, 4)
        XCTAssertEqual((layer.action(forKey: "shadowOffset") as? LoomBasicAnimation)?.fromValue as? CGSize, CGSize(width: 1, height: 2))
        XCTAssertEqual(components((layer.action(forKey: "borderColor") as? LoomBasicAnimation)?.fromValue as? LoomCoreColor), [0, 0, 0, 1])
        XCTAssertEqual(((layer.action(forKey: "shadowOpacity") as? LoomBasicAnimation)?.fromValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual((layer.action(forKey: "contentsRect") as? LoomBasicAnimation)?.fromValue as? CGRect, CGRect(x: 0, y: 0, width: 1, height: 1))
        let contents = try XCTUnwrap(layer.action(forKey: "contents") as? LoomBasicAnimation)
        XCTAssertNil(contents.fromValue)
        XCTAssertTrue(layer.action(forKey: "maskedCorners") is LoomTransition)
        for key in ["cornerCurve", "shadowPath", "contentsGravity", "minificationFilter", "magnificationFilter", "minificationFilterBias",
                    "allowsGroupOpacity", "allowsEdgeAntialiasing", "edgeAntialiasingMask", "opaque", "shouldRasterize", "rasterizationScale"] {
            XCTAssertNil(layer.action(forKey: key), key)
        }
        XCTAssertNil(layer.action(forKey: "backgroundColor"))
        layer.backgroundColor = red
        XCTAssertNil(layer.animationKeys())
        quiet { layer.backgroundColor = red }
        XCTAssertEqual(components((layer.action(forKey: "backgroundColor") as? LoomBasicAnimation)?.fromValue as? LoomCoreColor), [1, 0, 0, 1])
        layer.cornerCurve = .continuous
        layer.isOpaque = true
        XCTAssertNil(layer.animationKeys())
        layer.contents = NSObject()
        XCTAssertEqual(layer.animationKeys(), ["contents"])
    }

    func testAnimatedLookValuesArePresented() throws {
        let layer = presented()
        quiet { layer.backgroundColor = red }
        LoomTransaction.begin()
        LoomTransaction.setAnimationDuration(1)
        LoomTransaction.setAnimationTimingFunction(LoomMediaTimingFunction(name: .linear))
        layer.backgroundColor = blue
        layer.cornerRadius = 10
        LoomTransaction.commit()
        let move = LoomBasicAnimation(keyPath: "shadowOffset.height")
        move.fromValue = 0.0
        move.toValue = 10.0
        move.duration = 1
        move.beginTime = 100
        layer.add(move, forKey: "lift")
        clock = 100.5
        let shown = try XCTUnwrap(layer.presentation())
        let color = try XCTUnwrap(components(shown.backgroundColor))
        XCTAssertEqual(color[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(color[2], 0.5, accuracy: 1e-9)
        XCTAssertEqual(shown.cornerRadius, 5, accuracy: 1e-9)
        XCTAssertEqual(shown.shadowOffset.height, 5, accuracy: 1e-9)
        XCTAssertEqual(shown.shadowOffset.width, 0)
        XCTAssertTrue(shown.borderColor === layer.borderColor)
        clock = 102
        let ended = try XCTUnwrap(layer.presentation())
        XCTAssertTrue(ended.backgroundColor === blue)
        XCTAssertEqual(ended.cornerRadius, 10)
    }
    #endif
}
