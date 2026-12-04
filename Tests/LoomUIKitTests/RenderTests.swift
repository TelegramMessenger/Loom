#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RenderTests: XCTestCase {
    func testStackedBoxesRenderTopDown() throws {
        let host = try LoomHost("""
        VStack(spacing: 0) {
            Rect().frame(width: 100, height: 50).background("#ff0000").id("red")
            Rect().frame(width: 100, height: 50).background("#0000ff").id("blue")
        }
        """)
        let red = try host.frame(of: "red")
        let blue = try host.frame(of: "blue")
        XCTAssertLessThan(red.minY, blue.minY)
        let image = host.snapshot()
        XCTAssertEqual(image.color(x: Int(red.midX), y: Int(red.midY)), .red)
        XCTAssertEqual(image.color(x: Int(blue.midX), y: Int(blue.midY)), .blue)
        XCTAssertEqual(image.color(x: Int(red.midX), y: Int(red.minY) - 5), .white)
    }

    func testTextRendersUpright() throws {
        let host = try LoomHost("""
        VStack { Text("T").font(size: 160).foreground("#000000") }.frame(width: 300, height: 400)
        """)
        let image = host.snapshot()
        let ink = try XCTUnwrap(image.inkBounds())
        let band = max(1, ink.height / 4)
        let top = image.inkWidth(rows: ink.minY..<(ink.minY + band))
        let bottom = image.inkWidth(rows: (ink.maxY - band)..<ink.maxY)
        XCTAssertGreaterThan(top, bottom * 2, "the bar of the T is at the top")
    }

    func testRendersAtTheScreenScale() throws {
        let host = try LoomHost("Rect().frame(width: 10, height: 10).background(\"#00ff00\")")
        XCTAssertEqual(host.view.renderer.scale, host.window.screen.scale)
        let layer = try XCTUnwrap(host.view.content.sublayers?.first)
        XCTAssertEqual(layer.contentsScale, host.window.screen.scale)
    }
}

final class ScriptedPinch: UIPinchGestureRecognizer {
    var point = CGPoint.zero
    var scripted = UIGestureRecognizer.State.possible

    override var state: UIGestureRecognizer.State {
        get { scripted }
        set { scripted = newValue }
    }

    override func location(in view: UIView?) -> CGPoint { point }
}

final class ScriptedPan: LoomScrollPanGestureRecognizer {
    var start = CGPoint.zero
    var travel = CGPoint.zero
    var speed = CGPoint.zero
    var physicalOrigin: CGPoint?
    var scrollViewSpeed: CGPoint?
    var itemListSpeed: CGFloat = 0
    var scripted = UIGestureRecognizer.State.possible

    override var touchOrigin: CGPoint? { physicalOrigin }
    override var sampledVelocity: CGPoint? { scrollViewSpeed }
    override var itemListRevealVelocity: CGFloat { itemListSpeed }

    override var state: UIGestureRecognizer.State {
        get { scripted }
        set { scripted = newValue }
    }

    override func location(in view: UIView?) -> CGPoint { CGPoint(x: start.x + travel.x, y: start.y + travel.y) }
    override func translation(in view: UIView?) -> CGPoint { travel }
    override func velocity(in view: UIView?) -> CGPoint { speed }
}

struct LoomHost {
    let window: UIWindow
    let view: LoomView

    init(_ source: String, size: CGSize = CGSize(width: 300, height: 400), trust: LoomTrust = .untrusted) throws {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        window = UIWindow(frame: CGRect(origin: .zero, size: size))
        view = LoomView(document: doc, theme: LoomTheme.light, frame: window.bounds, trust: trust)
        window.addSubview(view)
        window.isHidden = false
        view.updateNow()
    }

    func frame(of id: String) throws -> CGRect {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        let element = try XCTUnwrap(found, "no element \(id)")
        return view.absoluteFrame(element)
    }

    func snapshot() -> Pixels {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            UIColor.white.setFill()
            context.fill(view.bounds)
            view.layer.render(in: context.cgContext)
        }
        return Pixels(image.cgImage!)
    }
}

extension XCTestCase {
    func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func center(_ host: LoomHost, _ id: String) throws -> CGPoint {
        let frame = try host.frame(of: id)
        return CGPoint(x: frame.midX, y: frame.midY)
    }
}

struct Pixels {
    enum Named: Equatable { case red, blue, white, black, other }

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = [UInt8](context.makeImage()!.dataProvider!.data! as Data)
    }

    func rgb(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let i = (y * width + x) * 4
        return (bytes[i], bytes[i + 1], bytes[i + 2])
    }

    func color(x: Int, y: Int) -> Named {
        let p = rgb(x: x, y: y)
        switch (p.r > 200, p.g > 200, p.b > 200, p.r < 60, p.g < 60, p.b < 60) {
        case (true, _, _, _, true, true): return .red
        case (_, _, true, true, true, _): return .blue
        case (true, true, true, _, _, _): return .white
        case (_, _, _, true, true, true): return .black
        default: return .other
        }
    }

    func isInk(x: Int, y: Int) -> Bool {
        let p = rgb(x: x, y: y)
        return Int(p.r) + Int(p.g) + Int(p.b) < 300
    }

    func inkBounds() -> (minY: Int, maxY: Int, height: Int)? {
        let rows = (0..<height).filter { y in (0..<width).contains { isInk(x: $0, y: y) } }
        guard let first = rows.first, let last = rows.last else { return nil }
        return (first, last + 1, last + 1 - first)
    }

    func inkWidth(rows: Range<Int>) -> Int {
        rows.map { y in (0..<width).filter { isInk(x: $0, y: y) }.count }.max() ?? 0
    }
}
#endif
