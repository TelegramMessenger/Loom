import LoomGeometry
import XCTest
@testable import LoomUI

final class ContextPaintPlanTests: XCTestCase {
    private final class Recorder: LoomPaintCanvas {
        var calls: [String] = []

        func save() { calls.append("save") }
        func restore() { calls.append("restore") }
        func translate(x: CGFloat, y: CGFloat) { calls.append("translate \(Double(x)) \(Double(y))") }
        func scale(x: CGFloat, y: CGFloat) { calls.append("scale \(Double(x)) \(Double(y))") }
        func concatenate(_ transform: CGAffineTransform) { calls.append("concatenate \(Double(transform.a)) \(Double(transform.tx)) \(Double(transform.ty))") }
        func clip(to shape: String) { calls.append("clip \(shape)") }
        func clip(to rect: CGRect, mask: Int) { calls.append("mask \(mask) \(text(rect))") }
        func setFill(_ color: Character) { calls.append("fill color \(color)") }
        func setStroke(_ color: Character) { calls.append("stroke color \(color)") }
        func setLine(width: CGFloat) { calls.append("width \(Double(width))") }
        func setLine(cap: Bool) { calls.append("cap \(cap)") }
        func setLine(join: UInt8) { calls.append("join \(join)") }
        func setLine(dash: [CGFloat]) { calls.append("dash \(dash.map { Double($0) })") }
        func fill(_ shape: String) { calls.append("fill \(shape)") }
        func fill(rect: CGRect) { calls.append("fill \(text(rect))") }
        func stroke(_ shape: String, width: CGFloat) { calls.append("stroke \(shape) \(Double(width))") }
        func draw(text item: Double, dirtyRect: CGRect) { calls.append("text \(item) \(text(dirtyRect))") }
        func draw(ink: Int8, dirtyRect: CGRect) { calls.append("ink \(ink) \(text(dirtyRect))") }

        private func text(_ rect: CGRect) -> String { [rect.minX, rect.minY, rect.width, rect.height].map { "\(Double($0))" }.joined(separator: ",") }
    }

    private typealias Plan = LoomPaintPlan<Recorder>

    private func replay(_ plan: Plan, dirty: CGRect = CGRect(x: 0, y: 0, width: 100, height: 50)) -> [String] {
        let recorder = Recorder()
        plan.replay(on: recorder, dirtyRect: dirty)
        return recorder.calls
    }

    func testAGroupPaintsInOrderAndOnlyAnIsolatedOneKeepsTheState() {
        let items: [Plan] = [.fill("a", "r"), .fill("b", "g")]
        let painted = ["fill color r", "fill a", "fill color g", "fill b"]
        XCTAssertEqual(replay(.group(items)), painted)
        XCTAssertEqual(replay(.isolated(items)), ["save"] + painted + ["restore"])
        XCTAssertEqual(replay(.clipped("c", items)), ["save", "clip c"] + painted + ["restore"])
    }

    func testCulledItemsPaintOnlyWhenTheDirtyRectReachesThem() {
        let item: [Plan] = [.prepared(1)]
        XCTAssertEqual(replay(.culled(CGRect(x: 90, y: 40, width: 20, height: 20), item)), ["ink 1 0.0,0.0,100.0,50.0"])
        XCTAssertEqual(replay(.culled(CGRect(x: 120, y: 0, width: 20, height: 20), item)), [])
    }

    func testATransformMovesTheDirtyRectBackIntoTheItemsSpace() {
        let shift = CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 10, ty: 20)
        let visible = Plan.culled(CGRect(x: 30, y: 0, width: 10, height: 10), [.text(3)])
        let outside = Plan.culled(CGRect(x: 60, y: 0, width: 10, height: 10), [.text(4)])
        XCTAssertEqual(replay(.transformed(shift, [visible, outside, .prepared(5)])),
                       ["save", "concatenate 2.0 10.0 20.0", "text 3.0 -5.0,-10.0,50.0,25.0", "ink 5 -5.0,-10.0,50.0,25.0", "restore"])
    }

    func testAStrokeSetsOnlyTheLineItAskedFor() {
        XCTAssertEqual(replay(.stroke("s", "r", .init(width: 1.5))), ["stroke color r", "width 1.5", "stroke s 1.5"])
        XCTAssertEqual(replay(.stroke("s", "r", .init(width: 2, cap: true, join: 1, dash: [4, 3]))),
                       ["stroke color r", "width 2.0", "cap true", "join 1", "dash [4.0, 3.0]", "stroke s 2.0"])
    }

    func testAnImageMaskIsFlippedIntoItsRect() {
        XCTAssertEqual(replay(.imageMask(7, CGRect(x: 5, y: 6, width: 20, height: 10), "r")),
                       ["save", "translate 5.0 16.0", "scale 1.0 -1.0", "mask 7 0.0,0.0,20.0,10.0", "fill color r", "fill 0.0,0.0,20.0,10.0", "restore"])
    }
}
