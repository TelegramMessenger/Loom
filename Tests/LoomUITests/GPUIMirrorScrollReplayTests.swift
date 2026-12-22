#if DEBUG && os(macOS)
import AppKit
import XCTest
@testable import LoomUI

final class GPUIMirrorScrollReplayTests: XCTestCase {
    private let size = CGSize(width: 200, height: 160)

    private func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    private func makeRoot() -> CALayer {
        let root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(origin: .zero, size: size)
        root.backgroundColor = color(1, 1, 1)
        return root
    }

    @discardableResult
    private func box(_ frame: CGRect, _ fill: CGColor?, in parent: CALayer) -> CALayer {
        let layer = CALayer()
        layer.delegate = LoomActionlessDelegate.shared
        layer.frame = frame
        layer.backgroundColor = fill
        parent.addSublayer(layer)
        return layer
    }

    private func word(_ bytes: [UInt8], _ index: Int) -> Int { (0 ..< 4).reduce(0) { $0 | Int(bytes[index + $1]) << (8 * $1) } }

    private func records(_ data: Data) -> [[UInt8]] {
        let bytes = [UInt8](data)
        var result: [[UInt8]] = []
        var index = 0
        while index < bytes.count {
            let length = word(bytes, index + 4)
            result.append(Array(bytes[index ..< index + length]))
            index += length
        }
        return result
    }

    func testScrollingKeepsEncodedRowsAndVisitsOnlyTheList() throws {
        let root = makeRoot()
        let viewport = box(CGRect(x: 10, y: 10, width: 180, height: 140), color(1, 1, 1), in: root)
        viewport.masksToBounds = true
        let content = box(CGRect(x: 0, y: 0, width: 180, height: 900), nil, in: viewport)
        var rows: [CALayer] = []
        for index in 0 ..< 36 {
            let row = box(CGRect(x: 0, y: CGFloat(index) * 25, width: 180, height: 25), index % 2 == 0 ? color(0.9, 1, 1) : nil, in: content)
            box(CGRect(x: 4, y: 4, width: 16, height: 16), color(0, 0, 1), in: row)
            box(CGRect(x: 28, y: 6, width: 80, height: 12), color(1, 0, 0), in: row)
            rows.append(row)
        }
        let mirror = GPUIMirror()
        let first = mirror.frame(root: root, size: size, scale: 2, time: 1)
        XCTAssertFalse(first.isUnchanged)
        XCTAssertGreaterThan(mirror.statistics.visited, 100)
        content.position.y -= 8
        let scrolled = mirror.frame(root: root, size: size, scale: 2, time: 2)
        XCTAssertFalse(scrolled.isUnchanged)
        XCTAssertLessThan(mirror.statistics.visited, 50)
        XCTAssertGreaterThan(mirror.statistics.reused, 20)
        let kept = records(scrolled.data).filter { $0[0] == 32 }
        XCTAssertFalse(kept.isEmpty)
        content.position.y -= 8
        let again = mirror.frame(root: root, size: size, scale: 2, time: 3)
        XCTAssertLessThan(mirror.statistics.visited, 50)
        XCTAssertFalse(records(again.data).filter { $0[0] == 32 }.isEmpty)
        rows[4].backgroundColor = color(1, 0, 0)
        let changed = mirror.frame(root: root, size: size, scale: 2, time: 4)
        XCTAssertFalse(changed.isUnchanged)
        XCTAssertLessThan(mirror.statistics.visited, 50)
        let fresh = GPUIMirror()
        let expected = GPUIRecordingSink()
        fresh.frame(root: root, size: size, scale: 2, time: 4, sink: expected)
        XCTAssertEqual(mirror.items.count > 0, true)
        XCTAssertEqual(fresh.items.count > 0, true)
    }

    func testTranslatedReplayMatchesAFreshWalkAfterClipAndOrderChanges() {
        let root = makeRoot()
        let viewport = box(CGRect(x: 0, y: 0, width: 200, height: 160), nil, in: root)
        viewport.masksToBounds = true
        let content = box(CGRect(x: 0, y: 0, width: 200, height: 480), nil, in: viewport)
        var rows: [CALayer] = []
        for index in 0 ..< 16 {
            rows.append(box(CGRect(x: 8, y: CGFloat(index) * 30, width: 184, height: 28), color(0, CGFloat(index) / 16, 1), in: content))
        }
        let mirror = GPUIMirror()
        func check(_ step: String) {
            CATransaction.flush()
            let sink = GPUIRecordingSink()
            mirror.frame(root: root, size: size, scale: 2, time: 1, sink: sink)
            let fresh = GPUIMirror()
            let expected = GPUIRecordingSink()
            fresh.frame(root: root, size: size, scale: 2, time: 1, sink: expected)
            XCTAssertEqual(onScreen(sink.items), onScreen(expected.items), step)
        }
        check("start")
        for step in 0 ..< 12 {
            content.position.y -= 6
            check("scroll \(step)")
        }
        rows[3].isHidden = true
        check("hide")
        viewport.bounds.origin.y += 10
        check("bounds")
        content.sublayers = content.sublayers?.reversed()
        check("order")
        rows[5].frame.origin.y += 4
        check("row move")
    }

    func testScrollingBackAndMutatingASiblingKeepsTheOtherRowsInPlace() {
        let root = makeRoot()
        let viewport = box(CGRect(x: 0, y: 0, width: 200, height: 160), nil, in: root)
        viewport.masksToBounds = true
        let content = box(CGRect(x: 0, y: 0, width: 200, height: 480), nil, in: viewport)
        var rows: [CALayer] = []
        for index in 0 ..< 16 {
            rows.append(box(CGRect(x: 8, y: CGFloat(index) * 30, width: 184, height: 28), color(0, CGFloat(index) / 16, 1), in: content))
        }
        let mirror = GPUIMirror()
        func check(_ step: String) {
            CATransaction.flush()
            let sink = GPUIRecordingSink()
            mirror.frame(root: root, size: size, scale: 2, time: 1, sink: sink)
            let fresh = GPUIMirror()
            let expected = GPUIRecordingSink()
            fresh.frame(root: root, size: size, scale: 2, time: 1, sink: expected)
            XCTAssertEqual(onScreen(sink.items), onScreen(expected.items), step)
            XCTAssertFalse(sink.items.contains { item in
                if case let .pushTransform(transform) = item { return transform.isIdentity }
                return false
            }, step)
        }
        check("start")
        for step in 0 ..< 3 {
            content.position.y -= 10
            check("scroll \(step)")
        }
        content.position.y += 30
        check("back")
        rows[2].backgroundColor = color(1, 0, 0)
        check("sibling")
    }

    private struct Mark: Equatable {
        var area: CGRect
        var tint: UInt32
    }

    private func onScreen(_ items: [GPUIItem]) -> [Mark] {
        var transforms = [CGAffineTransform.identity], marks: [Mark] = []
        for item in items {
            switch item {
            case let .quad(quad):
                marks.append(Mark(area: quad.rect.applying(transforms.last!), tint: quad.fill))
            case let .pushTransform(transform):
                transforms.append(transform.concatenating(transforms.last!))
            case .popTransform:
                transforms.removeLast()
            default:
                break
            }
        }
        return marks
    }
}
#endif
