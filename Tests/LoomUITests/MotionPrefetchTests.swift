#if os(macOS)
import CoreFoundation
import LoomCompiler
import LoomCore
import LoomPlatform
import XCTest
@testable import LoomUI

final class MotionPrefetchTests: XCTestCase {
    private let rowColors: [(hex: String, rgba: [UInt8])] = [
        ("#ff0000", [255, 0, 0, 255]),
        ("#00ff00", [0, 255, 0, 255]),
        ("#ff00ff", [255, 0, 255, 255]),
        ("#00ffff", [0, 255, 255, 255]),
        ("#ffff00", [255, 255, 0, 255]),
    ]

    private func makeView(withAttachment: Bool) throws -> LoomView {
        let attachment = withAttachment ? """
            if row == 9 {
                Rect().frame(width: 8, height: 8).fill("#0000ff").attach(id: 1, through: 12, edge: .top)
            }
        """ : ""
        let colors = rowColors.map { "\"\($0.hex)\"" }.joined(separator: ", ")
        let source = #"""
        let colors = [\#(colors)]
        ScrollView {
            List(spacing: 0) {
                for row in range(0, 100) key row {
                    ZStack {
                        Rect().fill(colors[row % 5]).frame(height: 20).fillWidth().id("row-\(row)")
                        \#(attachment)
                    }.fillWidth()
                }
            }
        }.frame(width: 100, height: 100).id("scroll")
        """#
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, theme: .light, frame: CGRect(x: 0, y: 0, width: 100, height: 100),
                            trust: .app, rendersInitially: false)
        view.runtime.rowHeightHint = { _, _ in 20 }
        view.lazyViewportPadding = 0
        view.lazyMargin = withAttachment ? 1.5 : 0.4
        view.lazyKeep = 2
        view.renderMargins = (0, 0)
        view.coalescesListScrollUpdates = false
        view.preferLayerBackedListRendering()
        return view
    }

    func testDefaultFrameBatchAndViewportPixelsMatchBaseline() throws {
        let view = try makeView(withAttachment: false)
        XCTAssertFalse(view.prefetchDefersDuringMotion)
        view.prefetchSlice = .infinity
        LoomView.beginFrameBatching()
        defer { LoomView.endFrameBatching() }
        view.updateNow()
        let rows = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let layer = try XCTUnwrap(view.element(id: "scroll")?.renderObject as? ScrollLayer)
        XCTAssertEqual(rows.children.count, 6)
        XCTAssertEqual(view.metrics.idlePasses, 0)
        LoomFrameCommit.frame(bracket: true) {
            XCTAssertEqual(rows.children.count, 8)
            XCTAssertEqual(view.metrics.idlePasses, 1)
        }
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                                              space: colorSpace, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                                CGImageAlphaInfo.premultipliedLast.rawValue))
        layer.render(in: context)
        let image = try XCTUnwrap(context.makeImage())
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        let goldenPixels = Data(rowColors.reversed().flatMap { color in
            (0..<2_000).flatMap { _ in color.rgba }
        })
        XCTAssertEqual(pixels, goldenPixels)
    }

    func testGlideRealizesRequiredRowsAndAttachmentBeforeBudgetedPrefetch() throws {
        let view = try makeView(withAttachment: true)
        view.prefetchDefersDuringMotion = true
        var wakes: [() -> Void] = []
        var rounds: [() -> Void] = []
        view.scheduleLazyPrefetchWake = { wakes.append($0) }
        view.scheduleLazyPrefetchFrame = { rounds.append($0) }
        view.lazyPrefetchClock = { 10 }
        LoomView.beginFrameBatching()
        defer { LoomView.endFrameBatching() }
        view.updateNow()

        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let rows = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertFalse(rows.isLazyRowRealized(8))
        XCTAssertFalse(rows.isLazyRowRealized(9))
        XCTAssertEqual(rounds.count, 1)
        XCTAssertEqual(wakes.count, 1)
        wakes.removeFirst()()

        let time = layer.content.convertTime(CACurrentMediaTime(), from: nil)
        LoomFrameCommit.frame(bracket: true) {
            layer.issueGlide(LoomGlideTrack(times: [time, time + 1], offsets: [0, 60], position: layer.content.position.y, interpolates: true))
            layer.glideReach = 40
            scroll.scrollOffset.y = 20
            view.applyScroll(scroll)
            XCTAssertTrue((1...8).allSatisfy { rows.isLazyRowRealized($0) })
            XCTAssertTrue(rows.isLazyRowRealized(9))
        }

        let countAfterGlide = rows.children.count
        XCTAssertEqual(wakes.count, 1)
        XCTAssertEqual(rounds.count, 1)
        rounds.removeFirst()()
        XCTAssertEqual(view.metrics.idlePasses, 0)
        XCTAssertEqual(rows.children.count, countAfterGlide)
        XCTAssertEqual(wakes.count, 1)
        XCTAssertEqual(rounds.count, 1)

        wakes.removeFirst()()
        rounds.removeFirst()()
        XCTAssertEqual(view.metrics.idlePasses, 1)
        XCTAssertEqual(rows.children.count, countAfterGlide + 2)
        XCTAssertTrue(rows.isLazyRowRealized(10))
        XCTAssertTrue(rows.isLazyRowRealized(11))
        XCTAssertFalse(rows.isLazyRowRealized(12))
    }

    func testOptedInPrefetchWakesWithoutAnotherScrollFrame() throws {
        let view = try makeView(withAttachment: false)
        view.prefetchDefersDuringMotion = true
        view.lazyPrefetchClock = {
            XCTAssertTrue(CATransaction.disableActions())
            return 10
        }
        LoomView.beginFrameBatching()
        defer { LoomView.endFrameBatching() }
        view.updateNow()
        let rows = try XCTUnwrap(view.runtime.lazyForEaches.first)
        LoomFrameCommit.frame(bracket: true) {
            XCTAssertEqual(view.metrics.idlePasses, 0)
            XCTAssertEqual(rows.children.count, 6)
        }

        let deadline = Date().addingTimeInterval(2)
        while view.metrics.idlePasses == 0, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(view.metrics.idlePasses, 1)
        XCTAssertEqual(rows.children.count, 8)
    }

    func testPrefetchRunsBetweenConsecutiveScrollFrames() throws {
        let view = try makeView(withAttachment: false)
        view.lazyMargin = 1.5
        view.prefetchDefersDuringMotion = true
        view.lazyPrefetchClock = { 10 }
        LoomView.beginFrameBatching()
        defer { LoomView.endFrameBatching() }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let rows = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertEqual(rows.children.count, 6)

        let runLoop = CFRunLoopGetMain()
        let frameInterval = 1.0 / 60
        let frameCount = 12
        var appliedFrames = 0
        var passesDuringMotion = 0
        let frames = try XCTUnwrap(CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), frameInterval, 0, 0) { timer in
            let passesBeforeFrame = view.metrics.idlePasses
            LoomFrameCommit.frame(bracket: true) {
                view.scrollByUser(scroll, by: 4)
                appliedFrames += 1
                XCTAssertEqual(scroll.scrollOffset.y, CGFloat(appliedFrames * 4))
                XCTAssertEqual(view.metrics.idlePasses, passesBeforeFrame)
            }
            if appliedFrames == 1 { XCTAssertEqual(passesBeforeFrame, 0) }
            if appliedFrames == frameCount {
                passesDuringMotion = passesBeforeFrame
                CFRunLoopTimerInvalidate(timer)
                CFRunLoopStop(runLoop)
            }
        })
        CFRunLoopAddTimer(runLoop, frames, .defaultMode)
        defer { CFRunLoopTimerInvalidate(frames) }
        CFRunLoopRunInMode(.defaultMode, 2, false)
        XCTAssertEqual(appliedFrames, frameCount)
        XCTAssertGreaterThan(passesDuringMotion, 0)
    }
}
#endif
