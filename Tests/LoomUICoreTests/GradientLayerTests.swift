import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

final class GradientLayerTests: XCTestCase {
    private let red = LoomCGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let green = LoomCGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private let blue = LoomCGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private func components(_ colors: [Any]?) -> [[Double]]? {
        LoomCoreGradientLayer.colorValues(colors).map { $0.map { [$0.red, $0.green, $0.blue, $0.alpha] } }
    }

    func testTheDefaultsAreCoreAnimations() {
        let gradient = LoomCAGradientLayer()
        XCTAssertNil(gradient.colors)
        XCTAssertNil(gradient.locations)
        XCTAssertEqual(gradient.startPoint, CGPoint(x: 0.5, y: 0))
        XCTAssertEqual(gradient.endPoint, CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(gradient.type.rawValue, "axial")
        XCTAssertEqual(LoomCAGradientLayerType.radial.rawValue, "radial")
        XCTAssertEqual(LoomCAGradientLayerType.conic.rawValue, "conic")
    }

    func testInitLayerCopiesNothing() {
        let gradient = LoomCAGradientLayer()
        gradient.colors = [red, blue]
        gradient.locations = [0.25, 0.75]
        gradient.startPoint = .zero
        gradient.type = .radial
        let copy = LoomCAGradientLayer(layer: gradient)
        XCTAssertNil(copy.colors)
        XCTAssertNil(copy.locations)
        XCTAssertEqual(copy.startPoint, CGPoint(x: 0.5, y: 0))
        XCTAssertEqual(copy.type.rawValue, "axial")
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

    private func presented() -> LoomCoreGradientLayer {
        let root = LoomCoreLayer()
        root.isHostRoot = true
        roots.append(root)
        let gradient = LoomCoreGradientLayer()
        root.addSublayer(gradient)
        LoomTransaction.flush()
        return gradient
    }

    private func quiet(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    func testEachKeyAnswersAsCoreAnimationDoes() throws {
        let detached = LoomCoreGradientLayer()
        for key in ["colors", "locations", "startPoint", "endPoint", "type"] {
            XCTAssertNil(detached.action(forKey: key), key)
        }
        let gradient = presented()
        quiet {
            gradient.colors = [red, blue]
            gradient.locations = [0.25, 0.75]
        }
        let colors = try XCTUnwrap(gradient.action(forKey: "colors") as? LoomBasicAnimation)
        XCTAssertEqual(components(colors.fromValue as? [Any]), [[1, 0, 0, 1], [0, 0, 1, 1]])
        let locations = try XCTUnwrap(gradient.action(forKey: "locations") as? LoomBasicAnimation)
        XCTAssertEqual(locations.fromValue as? [NSNumber], [0.25, 0.75])
        XCTAssertEqual(try XCTUnwrap(gradient.action(forKey: "startPoint") as? LoomBasicAnimation).fromValue as? CGPoint, CGPoint(x: 0.5, y: 0))
        XCTAssertEqual(try XCTUnwrap(gradient.action(forKey: "endPoint") as? LoomBasicAnimation).fromValue as? CGPoint, CGPoint(x: 0.5, y: 1))
        XCTAssertNil(gradient.action(forKey: "type"))
    }

    func testAChangeAnimatesAndIsPresented() throws {
        let gradient = presented()
        quiet {
            gradient.colors = [red, blue]
            gradient.locations = [0, 1]
        }
        LoomTransaction.begin()
        LoomTransaction.setAnimationDuration(1)
        LoomTransaction.setAnimationTimingFunction(LoomMediaTimingFunction(name: .linear))
        gradient.colors = [green, blue]
        gradient.locations = [0.5, 1]
        gradient.startPoint = .zero
        gradient.type = .radial
        LoomTransaction.commit()
        XCTAssertEqual(Set(gradient.animationKeys() ?? []), ["colors", "locations", "startPoint"])
        clock = 100.5
        let shown = try XCTUnwrap(gradient.presentation())
        let colors = try XCTUnwrap(components(shown.colors))
        XCTAssertEqual(colors.count, 2)
        XCTAssertEqual(colors[0][0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(colors[0][1], 0.5, accuracy: 1e-9)
        XCTAssertEqual(colors[1], [0, 0, 1, 1])
        XCTAssertEqual(shown.locations?.map(\.doubleValue), [0.25, 1])
        XCTAssertEqual(shown.startPoint, CGPoint(x: 0.25, y: 0))
        XCTAssertEqual(shown.type, .radial)
        clock = 102
        let ended = try XCTUnwrap(gradient.presentation())
        XCTAssertEqual(components(ended.colors), [[0, 1, 0, 1], [0, 0, 1, 1]])
        XCTAssertEqual(ended.startPoint, .zero)
    }

    private func animate(_ gradient: LoomCoreGradientLayer, _ key: String, from: Any?, to: Any?) {
        let animation = LoomBasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 100
        animation.beginTime = 50
        animation.timingFunction = LoomMediaTimingFunction(name: .linear)
        gradient.add(animation, forKey: key)
    }

    func testListsOfDifferentLengthsBlendUpToTheShorter() throws {
        let gradient = presented()
        quiet {
            gradient.colors = [green, blue, red]
            gradient.locations = [0, 0.5, 1]
        }
        animate(gradient, "colors", from: [red, blue], to: [green, blue, red])
        animate(gradient, "locations", from: [0, 1] as [NSNumber], to: [0, 0.5, 1] as [NSNumber])
        let shown = try XCTUnwrap(gradient.presentation())
        let colors = try XCTUnwrap(components(shown.colors))
        XCTAssertEqual(colors.count, 2)
        XCTAssertEqual(colors[0][0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(shown.locations?.map(\.doubleValue), [0, 0.75])
    }

    private final class Listener: LoomLayerBacking {
        var heard: [LoomLayerChanges] = []
        func layerDidCommit(_ layer: LoomCoreLayer, changes: LoomLayerChanges) { heard.append(changes) }
    }

    func testTheBackingHearsAGradientChange() {
        let gradient = presented()
        let listener = Listener()
        gradient.bind(listener)
        quiet { gradient.colors = [red, blue] }
        quiet { gradient.type = .conic }
        XCTAssertEqual(listener.heard, [.gradient, .gradient])
        quiet { gradient.colors = [LoomCGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), blue] }
        quiet { gradient.type = .conic }
        XCTAssertEqual(listener.heard.count, 2)
    }
    #endif
}
