import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class EffectMotionTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func render(_ box: String, onScreen: Bool = false) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("""
        state on = false
        ZStack(alignment: .topLeading) { \(box).animation(duration: 1, curve: "linear").id("box") }
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
        if onScreen {
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            windows.append(window)
        }
        view.updateNow()
        if onScreen { CATransaction.flush() }
        return view
    }

    private func layer(_ view: LoomView) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: "box")?.renderObject as? LoomLayer)
    }

    private func turn(_ view: LoomView, on: Bool = true) {
        view.runtime.set("on", .bool(on))
        view.updateNow()
    }

    private func width(_ path: Any?) throws -> CGFloat {
        (try XCTUnwrap(path) as! CGPath).boundingBoxOfPath.width
    }

    private func corners(_ path: Any?) throws -> Int {
        LoomSurfaceValues.elementCount((try XCTUnwrap(path) as! CGPath))
    }

    func testAShadowGrowsTogetherWithItsView() throws {
        for shadow in ["shadow(6)", "shadow(color: \"black\", radius: 4, y: 4)"] {
            for (from, to) in [(6, 6), (0, 12), (12, 0)] {
                let view = try render("Rect().fill(\"yellow\").cornerRadius(on ? \(to) : \(from)).\(shadow).frame(width: on ? 140 : 40, height: 40)")
                let box = try layer(view), name = "\(shadow), corners from \(from) to \(to)"
                turn(view)
                let growth = try XCTUnwrap(box.animation(forKey: "shadowPath") as? CABasicAnimation, name)
                XCTAssertEqual(try width(growth.fromValue), 40, name)
                XCTAssertEqual(try width(growth.toValue), 140, name)
                XCTAssertEqual(try corners(growth.fromValue), try corners(growth.toValue), name)
                XCTAssertEqual(try width(box.shadowPath), 140, name)
                XCTAssertEqual(growth.duration, 1, name)
            }
        }
    }

    func testTheShadowOfAListRowGrowsTogetherWithTheRow() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state on = false
        ScrollView { List { VStack { Rect().frame(width: 10, height: on ? 60 : 20); if on { Rect().frame(width: 5, height: 5) } }.fillWidth().background("yellow").shadow(6).id("box") } }
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
        view.structuralAnimation = 0.2
        view.updateNow()
        let row = try layer(view)
        turn(view)
        XCTAssertNotNil(row.animation(forKey: "bounds"))
        let growth = try XCTUnwrap(row.animation(forKey: "shadowPath") as? CABasicAnimation, "the shadow follows the row")
        XCTAssertEqual((growth.fromValue as! CGPath).boundingBoxOfPath.height, 20)
        XCTAssertEqual(growth.duration, 0.2)
    }

    func testAGradientGrowsTogetherWithItsView() throws {
        let view = try render("Rect().gradient(colors: [\"red\", \"blue\"]).cornerRadius(on ? 20 : 4).frame(width: on ? 140 : 40, height: 40)")
        let gradient = try XCTUnwrap(try layer(view).sublayers?.first { $0 is LoomGradientLayer })
        turn(view)
        let growth = try XCTUnwrap(gradient.animation(forKey: "bounds") as? CABasicAnimation, "the gradient follows the size")
        XCTAssertEqual((growth.fromValue as? NSValue)?.rectValue.width, 40)
        XCTAssertEqual(gradient.bounds.width, 140)
        XCTAssertNotNil(gradient.animation(forKey: "position"))
        let rounding = try XCTUnwrap(gradient.animation(forKey: "cornerRadius") as? CABasicAnimation, "the gradient follows the corners")
        XCTAssertEqual((rounding.fromValue as? NSNumber)?.doubleValue, 4)
        XCTAssertEqual(gradient.cornerRadius, 20)
    }

    func testAGradientThatReplacesAFillStartsWithItsSizeAndCorners() throws {
        let view = try render("Rect().fill(\"yellow\").gradient(on ? [\"colors\": [\"red\", \"blue\"]] : nil).cornerRadius(10).frame(width: on ? 140 : 40, height: 40)", onScreen: true)
        turn(view)
        let gradient = try XCTUnwrap(try layer(view).sublayers?.first { $0 is LoomGradientLayer })
        let growth = try XCTUnwrap(gradient.animation(forKey: "bounds") as? CABasicAnimation, "the gradient starts with the size of the fill")
        XCTAssertEqual((growth.fromValue as? NSValue)?.rectValue.width, 40)
        XCTAssertEqual(gradient.cornerRadius, 10)
        XCTAssertNil(gradient.animation(forKey: "cornerRadius"), "the corners were round before")
    }

    func testAMatchedGradientGrowsOutOfTheOldView() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state on = false
        ZStack(alignment: .topLeading) {
            if on {
                Rect().gradient(colors: ["red", "blue"]).frame(width: 140, height: 80).matchedGeometry("card").animation(duration: 1, curve: "linear").id("box")
            } else {
                Rect().gradient(colors: ["red", "blue"]).frame(width: 40, height: 30).matchedGeometry("card").animation(duration: 1, curve: "linear")
            }
        }
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
        view.structuralAnimation = 0
        view.updateNow()
        turn(view)
        let gradient = try XCTUnwrap(try layer(view).sublayers?.first { $0 is LoomGradientLayer })
        let growth = try XCTUnwrap(gradient.animation(forKey: "bounds") as? CABasicAnimation, "the gradient follows the size")
        XCTAssertEqual((growth.fromValue as? NSValue)?.rectValue.size, CGSize(width: 40, height: 30))
        XCTAssertEqual((gradient.animation(forKey: "position") as? CABasicAnimation)?.fromValue as? CGPoint, CGPoint(x: 20, y: 15))
        XCTAssertEqual(gradient.frame, CGRect(x: 0, y: 0, width: 140, height: 80))
    }
}
