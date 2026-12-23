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

    func testABoxWithUnequalCornersAnimatesItsFillAndBorder() throws {
        let view = try render("""
        Rect().fill(on ? "#ff0000" : "#0000ff").border(on ? "#00ff00" : "#000000", 2).cornerRadius(topLeading: 16, bottomTrailing: 6).frame(width: on ? 140 : 40, height: 40)
        """)
        let box = try layer(view)
        let fill = try XCTUnwrap(box.sublayers?.first { $0 is LoomBoxFillLayer } as? LoomBoxFillLayer)
        let border = try XCTUnwrap(box.sublayers?.first { $0 is LoomBorderLayer } as? LoomBorderLayer)
        turn(view)
        for shape in [fill, border] as [CAShapeLayer] {
            let growth = try XCTUnwrap(shape.animation(forKey: "path") as? CABasicAnimation, "\(type(of: shape)) follows the size")
            XCTAssertLessThanOrEqual(try width(growth.fromValue), 40)
            XCTAssertGreaterThan(try width(shape.path), 130)
        }
        let colour = try XCTUnwrap(fill.animation(forKey: "fillColor") as? CABasicAnimation, "the fill changes its colour smoothly")
        XCTAssertEqual((colour.fromValue as! CGColor).components, [0, 0, 1, 1])
        let edge = try XCTUnwrap(border.animation(forKey: "strokeColor") as? CABasicAnimation, "the border changes its colour smoothly")
        XCTAssertEqual((edge.fromValue as! CGColor).components, [0, 0, 0, 1])
    }

    func testACornerClipGrowsTogetherWithItsView() throws {
        let view = try render("ZStack { Rect().fill(\"red\").frame(width: 160, height: 40) }.cornerRadius(topLeading: 16, topTrailing: 6).clip().frame(width: on ? 140 : 60, height: 40)")
        let clip = try XCTUnwrap(try layer(view).mask as? LoomPathLayer)
        turn(view)
        XCTAssertTrue(try layer(view).mask === clip)
        let growth = try XCTUnwrap(clip.animation(forKey: "path") as? CABasicAnimation, "the clip follows the size")
        XCTAssertEqual(try width(growth.fromValue), 60)
        XCTAssertEqual(try width(clip.path), 140)
    }

    func testAnInterruptedBoxWithUnequalCornersTurnsAroundWhereItIs() throws {
        let view = try render("Rect().fill(\"red\").cornerRadius(18).cornerRadius(bottomLeading: 4).frame(width: on ? 140 : 40, height: 40)", onScreen: true)
        let fill = try XCTUnwrap(try layer(view).sublayers?.first { $0 is LoomBoxFillLayer } as? LoomBoxFillLayer)
        let clock = try XCTUnwrap(view.layer)
        clock.speed = 0
        clock.timeOffset = 1
        turn(view)
        CATransaction.flush()
        clock.timeOffset = 1.5
        CATransaction.flush()
        turn(view, on: false)
        let back = try XCTUnwrap(fill.animation(forKey: "path") as? CABasicAnimation)
        XCTAssertEqual(try width(back.fromValue), 90, accuracy: 0.5)
    }

    func testABoxKeepsItsFillWhenItsCornersBecomeEqual() throws {
        let view = try render("Rect().fill(\"#0000ff\").border(\"#000000\", 2).cornerRadius(18).cornerRadius(bottomLeading: on ? 18 : 4).frame(width: 80, height: 40)")
        let box = try layer(view)
        XCTAssertNotNil(box.sublayers?.first { $0 is LoomBoxFillLayer })
        turn(view)
        XCTAssertTrue(box.sublayers?.isEmpty ?? true)
        XCTAssertEqual(box.backgroundColor?.components, [0, 0, 1, 1])
        if let colour = box.animation(forKey: "backgroundColor") as? CABasicAnimation {
            let start = try XCTUnwrap(colour.fromValue, "the background starts from nothing and blinks")
            XCTAssertEqual((start as! CGColor).components, [0, 0, 1, 1])
        }
        XCTAssertNil(box.animation(forKey: "cornerRadius"), "the corners start from square ones")
        XCTAssertNil(box.animation(forKey: "borderWidth"), "the border grows from nothing")
    }

    func testCornersThatBecomeEqualStayRound() throws {
        for content in ["ZStack { Rect().fill(\"red\").frame(width: 160, height: 40) }.clip()", "Rect().border(\"#000000\", 2)", "Rect().gradient(colors: [\"red\", \"blue\"])"] {
            for corners in ["cornerRadius(bottomLeading: on ? 18 : 4)", "corners(on ? nil : [\"bottomLeading\": 4])"] {
                let view = try render("\(content).cornerRadius(18).\(corners).frame(width: 80, height: 40)", onScreen: true)
                let box = try layer(view)
                XCTAssertEqual(box.cornerRadius, 0)
                turn(view)
                for part in [box] + Renderer.gradientLayers(box) {
                    XCTAssertEqual(part.cornerRadius, 18, "\(content).\(corners)")
                    XCTAssertNil(part.animation(forKey: "cornerRadius"), "\(content).\(corners): the corners start from square ones")
                }
            }
        }
    }

    func testABoxKeepsItsOutlineWhenItsCornersBecomeUnequal() throws {
        let view = try render("Rect().fill(on ? \"#ff0000\" : \"#0000ff\").border(\"#000000\", 2).cornerRadius(18).cornerRadius(bottomLeading: on ? 4 : 18).frame(width: on ? 140 : 60, height: 40)", onScreen: true)
        let box = try layer(view)
        XCTAssertNotNil(box.presentation())
        turn(view)
        XCTAssertNil(box.animation(forKey: "backgroundColor"), "the old background shows behind the new corners")
        XCTAssertNil(box.animation(forKey: "borderWidth"), "the old border shows behind the new one")
        let fill = try XCTUnwrap(box.sublayers?.first { $0 is LoomBoxFillLayer } as? LoomBoxFillLayer)
        let border = try XCTUnwrap(box.sublayers?.first { $0 is LoomBorderLayer } as? LoomBorderLayer)
        for (shape, width) in [(fill, 60), (border, 58)] as [(CAShapeLayer, CGFloat)] {
            let growth = try XCTUnwrap(shape.animation(forKey: "path") as? CABasicAnimation, "\(type(of: shape)) starts from the old outline")
            let start = growth.fromValue as! CGPath
            XCTAssertEqual(start.boundingBoxOfPath.width, width, accuracy: 0.01)
            XCTAssertFalse(start.contains(CGPoint(x: 3, y: 37)), "the old corner is round")
        }
        XCTAssertEqual(((fill.animation(forKey: "fillColor") as? CABasicAnimation)?.fromValue as! CGColor?)?.components, [0, 0, 1, 1])
    }

    func testAShapeMaskGrowsTogetherWithItsView() throws {
        for mask in ["capsule", "circle"] {
            let view = try render("Rect().fill(\"red\").mask(\"\(mask)\").frame(width: on ? 60 : 30, height: on ? 60 : 30)")
            let shape = try XCTUnwrap(try layer(view).mask as? LoomPathLayer, mask)
            turn(view)
            let growth = try XCTUnwrap(shape.animation(forKey: "path") as? CABasicAnimation, mask)
            XCTAssertEqual(try width(growth.fromValue), 30, mask)
            XCTAssertEqual(try width(shape.path), 60, mask)
        }
    }

    func testAPathAnimatesItsColoursAndLineWidth() throws {
        for motion in ["", ".colorAnimation(duration: 0.5)"] {
            let view = try render("Path(\"M0 0 L10 0 L5 8 Z\").fill(on ? \"#ff0000\" : \"#0000ff\").border(on ? \"#00ff00\" : \"#000000\", on ? 6 : 1).frame(width: 40, height: 40)\(motion)")
            let shape = try XCTUnwrap(try layer(view).sublayers?.first { $0 is LoomPathLayer } as? LoomPathLayer)
            turn(view)
            let fill = try XCTUnwrap(shape.animation(forKey: "fillColor") as? CABasicAnimation, "the fill changes its colour smoothly")
            XCTAssertEqual((fill.fromValue as! CGColor).components, [0, 0, 1, 1])
            XCTAssertEqual(fill.duration, motion.isEmpty ? 1 : 0.5)
            let stroke = try XCTUnwrap(shape.animation(forKey: "strokeColor") as? CABasicAnimation, "the stroke changes its colour smoothly")
            XCTAssertEqual((stroke.fromValue as! CGColor).components, [0, 0, 0, 1])
            let line = try XCTUnwrap(shape.animation(forKey: "lineWidth") as? CABasicAnimation, "the stroke changes its width smoothly")
            XCTAssertEqual((line.fromValue as? NSNumber)?.doubleValue, 1)
            XCTAssertEqual(shape.lineWidth, 6)
        }
    }

    func testAPathFadesItsFillInAndOut() throws {
        let view = try render("Path(\"M0 0 L10 0 L5 8 Z\").fill(on ? \"clear\" : \"#0000ff\").frame(width: 40, height: 40)")
        let shape = try XCTUnwrap(try layer(view).sublayers?.first { $0 is LoomPathLayer } as? LoomPathLayer)
        for (on, from, to) in [(true, 1, 0), (false, 0, nil)] as [(Bool, CGFloat, CGFloat?)] {
            turn(view, on: on)
            let fade = try XCTUnwrap(shape.animation(forKey: "fillColor") as? CABasicAnimation, "on: \(on)")
            XCTAssertEqual((fade.fromValue as! CGColor).components, [0, 0, 1, from], "on: \(on)")
            XCTAssertEqual((fade.toValue as! CGColor?)?.components, to.map { [0, 0, 1, $0] }, "on: \(on)")
        }
        XCTAssertEqual(shape.fillColor?.components, [0, 0, 1, 1])
    }
}
