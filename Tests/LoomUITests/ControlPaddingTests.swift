import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ControlPaddingTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func view(_ source: String, rtl: Bool = false) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), theme: .light, frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        if rtl { view.userInterfaceLayoutDirection = .rightToLeft }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func click(_ view: LoomView, _ point: CGPoint) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        view.updateNow()
    }

    private func value(_ view: LoomView) -> Double { view.runtime.value(of: "v")?.asDouble ?? -1 }

    func testPaddingInsetsWhatAControlDrawsInsteadOfStretchingIt() throws {
        let view = try view("""
        state on = true
        state v = 50.0
        VStack(alignment: .center) {
            Toggle(isOn: $on).padding(10).id("toggle")
            Slider(value: $v, min: 0, max: 100).padding(10).frame(width: 220).id("slider")
            Progress(0.5).padding(10).frame(width: 220).id("progress")
            ColorPicker(color: "#2481cc").padding(10).frame(width: 220).id("color")
        }
        """)
        let toggle = try XCTUnwrap(view.element(id: "toggle"))
        XCTAssertEqual(toggle.frame.size, CGSize(width: 64, height: 44))
        XCTAssertEqual((toggle.renderObject as? CALayer)?.bounds.size, CGSize(width: 44, height: 24))
        let slider = try XCTUnwrap(view.element(id: "slider")?.renderObject as? BarLayer)
        XCTAssertEqual(slider.knob.frame, CGRect(x: 89, y: 0, width: 22, height: 22))
        XCTAssertEqual(slider.track.frame.width, 200)
        let progress = try XCTUnwrap(view.element(id: "progress")?.renderObject as? BarLayer)
        XCTAssertEqual(progress.track.frame, CGRect(x: 0, y: 0, width: 200, height: 6))
        XCTAssertEqual(progress.fill.frame, CGRect(x: 0, y: 0, width: 100, height: 6))
        XCTAssertEqual((view.element(id: "color")?.renderObject as? CALayer)?.bounds.size, CGSize(width: 200, height: 122))
    }

    func testAClickOnAPaddedSliderFollowsItsTrack() throws {
        for (arguments, track) in [("", 200.0), (", knob: 20", 180.0), (", lineWidth: 3", 200.0)] {
            for rtl in [false, true] {
                let view = try view("""
                state v = 50.0
                VStack { Slider(value: $v, min: 0, max: 100\(arguments)).padding(leading: 40, trailing: 10).frame(width: 250).id("slider") }
                """, rtl: rtl)
                let frame = view.absoluteFrame(try XCTUnwrap(view.element(id: "slider")))
                let leading = 40 + (200 - track) / 2 + track / 4
                try click(view, CGPoint(x: rtl ? frame.maxX - leading : frame.minX + leading, y: frame.midY))
                XCTAssertEqual(value(view), 25, accuracy: 0.5, "\(arguments) rtl \(rtl)")
            }
        }
    }

    func testARotatedSliderWithPaddingOnOneSideTakesClicksOnItsTrack() throws {
        let view = try view("""
        state v = 50.0
        VStack { Slider(value: $v, min: 0, max: 100).padding(leading: 40).frame(width: 240).rotation(90).margin(120).id("slider") }
        """)
        let slider = try XCTUnwrap(view.element(id: "slider")?.renderObject as? BarLayer)
        try click(view, slider.convert(CGPoint(x: 50, y: slider.bounds.midY), to: view.layer))
        XCTAssertEqual(value(view), 25, accuracy: 0.5)
    }

    func testAMirroredSliderLeavesClicksBesideItsFrameToTheNextView() throws {
        let view = try view("""
        state v = 50.0
        HStack(spacing: 0) {
            Rect().frame(width: 60, height: 22).onTap { v = 1 }.id("next")
            Slider(value: $v, min: 0, max: 100).padding(trailing: 40).frame(width: 200)
        }
        """, rtl: true)
        let next = view.absoluteFrame(try XCTUnwrap(view.element(id: "next")))
        try click(view, CGPoint(x: next.minX + 10, y: next.midY))
        XCTAssertEqual(value(view), 1)
    }
}
