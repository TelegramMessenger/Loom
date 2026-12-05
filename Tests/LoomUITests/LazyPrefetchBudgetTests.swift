import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class LazyPrefetchBudgetTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows.removeAll()
        super.tearDown()
    }

    private func makeView(source: String? = nil, configure: (LoomView) -> Void) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source ?? document).encoded())
        let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 250, height: 200), trust: .app, rendersInitially: false)
        view.runtime.rowHeightHint = { _, _ in 20 }
        configure(view)
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func accessibilityLabels(_ view: LoomView) -> [String] {
        view.accessibilityChildrenThroughScrollAreas().compactMap { ($0 as? LoomAccessibilityElement)?.accessibilityLabel() }
    }

    private let document = #"""
    ScrollView {
        List(spacing: 0) {
            for row in range(0, 220) key row {
                VStack(spacing: 0) {
                    Text("Row \(row)").id("text-\(row)")
                        .accessibility(role: "button", label: "Row \(row)").onTap { }
                }.frame(height: 20).fillWidth().background(.card).id("row-\(row)")
            }
        }.id("rows")
    }.frame(width: 250, height: 200).id("scroll")
    """#

    func testCoveredOverlayOptInDoesNotAddWorkToTheInitialRender() throws {
        let source = #"""
        ScrollView {
            ZStack(alignment: .topLeading) {
                List(spacing: 0) {
                    for row in range(0, 220) key row {
                        Text("Row \(row)").frame(height: 20).fillWidth()
                    }
                }.fillWidth()
                Rect().fill(.card).frame(width: 250, height: 200).id("skeleton")
            }.fillWidth()
        }.frame(width: 250, height: 200)
        """#
        let baseline = try makeView(source: source) { _ in }
        let covered = try makeView(source: source) { $0.allowsCoveredListInLayoutOverlay = true }
        XCTAssertTrue(covered.element(id: "skeleton")?.rendered == true)
        XCTAssertGreaterThan(baseline.renderer.renders, 0)
        XCTAssertEqual(covered.renderer.renders, baseline.renderer.renders)
        XCTAssertEqual(covered.renderer.scopedRenders, baseline.renderer.scopedRenders)
        XCTAssertEqual(covered.renderer.createdLayers, baseline.renderer.createdLayers)
        XCTAssertEqual(covered.runtime.liveElements, baseline.runtime.liveElements)
    }

    func testPrefetchStopsAtTimeAndRowLimitsAcrossFramesAndKeepsVisibleRows() throws {
        var frames: [() -> Void] = []
        var readings = 0
        var enforceDeadline = true
        let view = try makeView {
            $0.budgetsLazyListPrefetch = { $0.style.id == "rows" }
            $0.scheduleLazyPrefetchFrame = { frames.append($0) }
            $0.scheduleLazyPrefetchWake = { $0() }
            $0.lazyPrefetchClock = {
                defer { readings += 1 }
                return enforceDeadline && readings > 1 ? 100.005 : 100
            }
        }
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        func assertVisible(_ rows: Range<Int>) throws {
            for index in rows {
                let row = try XCTUnwrap(list.lazyRows?[index], "row \(index)")
                XCTAssertTrue(row.layoutChildren.allSatisfy { $0.renderObject != nil }, "row \(index)")
            }
        }
        try assertVisible(0..<10)
        let before = list.children.count
        XCTAssertEqual(frames.count, 1)
        try XCTUnwrap(frames.first)()
        frames.removeFirst()
        XCTAssertEqual(list.children.count - before, 1)
        XCTAssertEqual(frames.count, 1)

        enforceDeadline = false
        let afterDeadline = list.children.count
        try XCTUnwrap(frames.first)()
        frames.removeFirst()
        XCTAssertEqual(list.children.count - afterDeadline, 2)
        XCTAssertEqual(frames.count, 1)
        view.scroll(scroll, toOffset: 800, animated: false)
        XCTAssertEqual(scroll.scrollOffset.y, 800)
        try assertVisible(40..<50)
        XCTAssertEqual(frames.count, 1)
    }

    func testOptedInLayoutPrefetchFillsMarginAfterWakeWithinTheExistingBudget() throws {
        var frames: [() -> Void] = []
        var wakes: [() -> Void] = []
        var clockReads = 0
        var enforceDeadline = true

        func make(prefetchesAfterLayout: Bool) throws -> LoomView {
            try makeView { view in
                view.lazyRefill = 0
                view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
                if prefetchesAfterLayout {
                    view.prefetchesBudgetedLazyListsAfterLayout = { $0.style.id == "rows" }
                }
                view.scheduleLazyPrefetchFrame = { frames.append($0) }
                view.scheduleLazyPrefetchWake = { wakes.append($0) }
                view.lazyPrefetchClock = {
                    defer { clockReads += 1 }
                    return enforceDeadline && clockReads > 1 ? 100.005 : 100
                }
            }
        }

        let baseline = try make(prefetchesAfterLayout: false)
        let baselineLoop = try XCTUnwrap(baseline.runtime.lazyForEaches.first)
        XCTAssertTrue(frames.isEmpty)
        XCTAssertEqual(baseline.metrics.idlePasses, 0)
        wakes.removeAll()

        let view = try make(prefetchesAfterLayout: true)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let filledRows = loop.children.count
        XCTAssertEqual(filledRows, baselineLoop.children.count)
        for index in 0..<10 {
            XCTAssertNotNil(view.element(id: "row-\(index)")?.renderObject)
        }
        XCTAssertEqual(wakes.count, 1)
        XCTAssertEqual(frames.count, 1)
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(loop.children.count, filledRows)
        XCTAssertEqual(view.metrics.idlePasses, 0)
        XCTAssertEqual(clockReads, 0)

        try XCTUnwrap(wakes.popLast())()
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(view.metrics.idlePasses, 1)
        XCTAssertEqual(loop.children.count, filledRows + 1)

        enforceDeadline = false
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(view.metrics.idlePasses, 2)
        XCTAssertEqual(loop.children.count, filledRows + 3)
        for _ in 0..<20 {
            guard let frame = frames.popLast() else { break }
            let count = loop.children.count
            frame()
            XCTAssertLessThanOrEqual(loop.children.count - count, 2)
        }
        XCTAssertTrue(frames.isEmpty)
        XCTAssertFalse(view.hasPendingPrefetch)
        XCTAssertTrue(loop.isLazyRowRealized(25))
        XCTAssertFalse(loop.isLazyRowRealized(26))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testFullLayoutPrefetchWaitsForWakeWhenVisibleRowsWereAlreadyFilled() throws {
        var frames: [() -> Void] = []
        var wakes: [() -> Void] = []
        let view = try makeView { view in
            view.lazyRefill = 0
            view.lazyMargin = 0
            view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
            view.scheduleLazyPrefetchFrame = { frames.append($0) }
            view.scheduleLazyPrefetchWake = { wakes.append($0) }
            view.lazyPrefetchClock = { 100 }
        }
        let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let filledRows = loop.children.count
        XCTAssertTrue(frames.isEmpty)
        try XCTUnwrap(wakes.popLast())()

        view.lazyMargin = 1.5
        view.prefetchesBudgetedLazyListsAfterLayout = { $0.style.id == "rows" }
        view.update(force: true)

        XCTAssertEqual(loop.children.count, filledRows)
        XCTAssertEqual(wakes.count, 1)
        XCTAssertEqual(frames.count, 1)
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(view.metrics.idlePasses, 0)
        try XCTUnwrap(wakes.popLast())()
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(loop.children.count, filledRows + 2)
    }

    func testHostCanResumePrefetchAfterRestoringMarginsWithoutScrolling() throws {
        var frames: [() -> Void] = []
        var wakes: [() -> Void] = []
        let view = try makeView { view in
            view.lazyRefill = 0
            view.lazyMargin = 0
            view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
            view.scheduleLazyPrefetchFrame = { frames.append($0) }
            view.scheduleLazyPrefetchWake = { wakes.append($0) }
            view.lazyPrefetchClock = { 100 }
        }
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let offset = scroll.scrollOffset
        let filledRows = loop.children.count
        let flushes = view.runtime.stats.flushes
        var scrollEvents = 0
        view.onScroll = { _ in scrollEvents += 1 }
        XCTAssertTrue(frames.isEmpty)

        view.lazyMargin = 1.5
        view.resumeScrollWindowPrefetch()
        view.resumeScrollWindowPrefetch()

        XCTAssertEqual(view.runtime.stats.flushes, flushes)
        XCTAssertEqual(loop.children.count, filledRows)
        XCTAssertEqual(frames.count, 1)
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(view.metrics.idlePasses, 0)

        try XCTUnwrap(wakes.popLast())()
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(loop.children.count, filledRows + 2)
        XCTAssertEqual(view.metrics.idlePasses, 1)
        XCTAssertEqual(scroll.scrollOffset, offset)
        XCTAssertEqual(scrollEvents, 0)
    }

    func testIdleLayoutPrefetchSelfSchedulesUntilTheMarginIsFilled() throws {
        for restoresMargin in [false, true] {
            let view = try makeView { view in
                view.lazyRefill = 0
                view.lazyMargin = restoresMargin ? 0 : 1.5
                view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
                view.prefetchesBudgetedLazyListsAfterLayout = { $0.style.id == "rows" }
                view.lazyPrefetchClock = { 100 }
            }
            let scroll = try XCTUnwrap(view.element(id: "scroll"))
            let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
            let filledElements = view.runtime.liveElements
            let filledRows = loop.children.count
            if restoresMargin {
                XCTAssertFalse(view.hasPendingPrefetch)
                view.lazyMargin = 1.5
            }
            XCTAssertTrue(view.hasPendingPrefetch)
            XCTAssertEqual(view.metrics.idlePasses, 0)
            XCTAssertEqual(view.runtime.liveElements, filledElements)
            XCTAssertFalse(loop.isLazyRowRealized(25))

            runUntilPrefetchDrains(view)

            XCTAssertFalse(view.hasPendingPrefetch)
            XCTAssertGreaterThan(view.runtime.liveElements, filledElements)
            XCTAssertEqual(view.metrics.idlePasses, (26 - filledRows + 1) / 2)
            XCTAssertTrue(loop.isLazyRowRealized(25))
            XCTAssertFalse(loop.isLazyRowRealized(26))
            XCTAssertEqual(scroll.scrollOffset.y, 0)
        }
    }

    private func runUntilPrefetchDrains(_ view: LoomView) {
        let deadline = Date().addingTimeInterval(3)
        while view.hasPendingPrefetch, Date() < deadline {
            RunLoop.main.run(mode: .default, before: deadline)
        }
    }

    func testIdleLayoutPrefetchWaitsForAHeldContactOnAnotherScroll() throws {
        let source = """
        ZStack(alignment: .topLeading) {
            \(document)
            ScrollView {
                Text("Other").frame(width: 80, height: 100).onTap { }
            }.frame(width: 80, height: 40).id("other")
        }
        """
        var frames: [() -> Void] = []
        let view = try makeView(source: source) { view in
            view.lazyMargin = 0
            view.lazyRefill = 0
            view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
            view.prefetchesBudgetedLazyListsAfterLayout = { $0.style.id == "rows" }
            view.scheduleLazyPrefetchFrame = { frames.append($0) }
            view.scheduleLazyPrefetchWake = { $0() }
            view.lazyPrefetchClock = { 100 }
        }
        let other = try XCTUnwrap(view.element(id: "other"))
        let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let filledRows = loop.children.count
        view.lazyMargin = 1.5
        XCTAssertEqual(frames.count, 1)

        let point = view.convert(CGPoint(x: other.frame.midX, y: other.frame.midY), to: nil)
        let window = try XCTUnwrap(view.window)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                            clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown))

        try XCTUnwrap(frames.popLast())()
        view.update(force: true)
        XCTAssertTrue(view.hasPendingPrefetch)
        XCTAssertTrue(frames.isEmpty)
        XCTAssertEqual(loop.children.count, filledRows)
        XCTAssertEqual(view.metrics.idlePasses, 0)

        view.mouseUp(with: try event(.leftMouseUp))

        XCTAssertEqual(frames.count, 1)
        try XCTUnwrap(frames.popLast())()
        XCTAssertEqual(loop.children.count, filledRows + 2)
        XCTAssertEqual(view.metrics.idlePasses, 1)
    }

    func testWheelBeginStopsIdleLayoutPrefetch() throws {
        let view = try makeView { view in
            view.lazyRefill = 0
            view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
            view.prefetchesBudgetedLazyListsAfterLayout = { $0.style.id == "rows" }
        }
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let filledElements = view.runtime.liveElements
        XCTAssertTrue(view.hasPendingPrefetch)
        let scrollEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0))
        scrollEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        scrollEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: 128)
        let event = try XCTUnwrap(NSEvent(cgEvent: scrollEvent))

        view.scrollWheel(with: event, scrolling: scroll)
        runUntilPrefetchDrains(view)

        XCTAssertFalse(view.hasPendingPrefetch)
        XCTAssertEqual(view.runtime.liveElements, filledElements)
        XCTAssertEqual(view.metrics.idlePasses, 0)
    }

    func testBudgetedCoveredListMovesOnePointWithoutRendering() throws {
        for followsNative in [false, true] {
            var frames: [() -> Void] = []
            let view = try makeView {
                $0.budgetsLazyListPrefetch = { $0.style.id == "rows" }
                $0.updatesNativeContentOnScroll = !followsNative
                $0.lazyMargin = 0.05
                $0.lazyPrefetchClock = { 100 }
                $0.scheduleLazyPrefetchFrame = { frames.append($0) }
                $0.scheduleLazyPrefetchWake = { $0() }
            }
            let scroll = try XCTUnwrap(view.element(id: "scroll"))
            view.scroll(scroll, toOffset: 81, animated: false)
            for _ in 0..<20 {
                guard !frames.isEmpty else { break }
                frames.removeFirst()()
            }
            XCTAssertFalse(view.hasPendingPrefetch)
            let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
            XCTAssertTrue(loop.isLazyRowRealized(15))
            XCTAssertFalse(loop.isLazyRowRealized(16))
            view.coalescesListScrollUpdates = true
            let renders = view.renderer.renders
            let scopedRenders = view.renderer.scopedRenders

            view.scrollByUser(scroll, by: 1)

            XCTAssertEqual(scroll.scrollOffset.y, 82)
            XCTAssertEqual(view.renderer.renders, renders)
            XCTAssertEqual(view.renderer.scopedRenders, scopedRenders)
        }
    }

    func testBudgetedPrefetchYieldsTheFillTurnAndLeavesPendingUpdatesForTheNormalPass() throws {
        let source = #"""
        state rows: [int] = []
        state label = "Before"
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    Text("\(label) \(row)").frame(height: 20).fillWidth().id("row-\(row)")
                }
            }.id("rows")
        }.frame(width: 250, height: 200).id("scroll")
        """#
        var frames: [() -> Void] = []
        var wakes: [() -> Void] = []
        var budgetChecks = 0
        let view = try makeView(source: source) { view in
            view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
            view.scheduleLazyPrefetchFrame = { frames.append($0) }
            view.scheduleLazyPrefetchWake = { wakes.append($0) }
            view.lazyPrefetchClock = { budgetChecks += 1; return 100 }
        }

        view.runtime.set("rows", .list((0..<100).map { .int($0) }))
        view.updateNow()
        let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let visible = try XCTUnwrap(view.element(id: "row-0"))
        let filledRows = loop.children.count
        let idlePasses = view.metrics.idlePasses
        XCTAssertNotNil(visible.renderObject)
        XCTAssertEqual(wakes.count, 1)
        XCTAssertFalse(frames.isEmpty)
        frames.removeFirst()()
        XCTAssertEqual(loop.children.count, filledRows)
        XCTAssertEqual(view.metrics.idlePasses, idlePasses)
        XCTAssertEqual(budgetChecks, 0)

        wakes.removeFirst()()
        view.runtime.set("label", .string("After"))
        let flushes = view.runtime.stats.flushes
        XCTAssertFalse(frames.isEmpty)
        frames.removeFirst()()
        XCTAssertEqual(view.runtime.stats.flushes, flushes)
        XCTAssertEqual(visible.style.text, "Before 0")
        XCTAssertEqual(view.metrics.idlePasses, idlePasses)
        XCTAssertEqual(budgetChecks, 0)

        view.updateNow()
        XCTAssertEqual(visible.style.text, "After 0")
        XCTAssertFalse(frames.isEmpty)
        frames.removeFirst()()
        XCTAssertEqual(view.metrics.idlePasses, idlePasses + 1)
        XCTAssertEqual(loop.children.count - filledRows, 2)
        XCTAssertGreaterThan(budgetChecks, 0)
    }

    func testRecyclingPreservesKeyedFadeGhostAndCrossfade() throws {
        let source = #"""
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    VStack {
                        Text("Row \(item.id)").id("text-\(item.id)")
                    }.frame(height: 20).fillWidth().background(.card).id("row-\(item.id)")
                }
            }.id("rows")
        }.frame(width: 250, height: 200).id("scroll")
        """#
        func item(_ id: Int) -> Value { .record(["id": .int(id)]) }
        func make(recycles: Bool) throws -> LoomView {
            try makeView(source: source) { view in
                view.renderMargins = (0, 0)
                view.lazyMargin = 0
                view.lazyKeep = 0.25
                view.coalescesListScrollUpdates = false
                view.preferLayerBackedListRendering()
                view.structuralRowFadeListIDs = ["rows"]
                view.crossfadesListMoves = true
                if recycles { view.lazyRowRecyclingKind = { list, _ in list.style.id == "rows" ? "row" : nil } }
                view.runtime.set("items", .list((0..<150).map(item)))
            }
        }
        let recycled = try make(recycles: true)
        let baseline = try make(recycles: false)
        let views = [recycled, baseline]
        let curve = LoomCurve.timed(.bezier(0.38, 0.70, 0.125, 1), duration: 0.08, delay: 0)
        func row(_ view: LoomView, _ id: Int) throws -> CALayer {
            try XCTUnwrap(view.element(id: "row-\(id)")?.renderObject as? CALayer)
        }
        func opacityFade(_ layer: CALayer, _ key: String, line: UInt = #line) throws -> [Double] {
            let fade = try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation,
                                    "\(key), found \(layer.animationKeys() ?? []), attached \(layer.superlayer != nil)", line: line)
            XCTAssertEqual(fade.keyPath, "opacity")
            let timing = try XCTUnwrap(fade.timingFunction)
            let from = try XCTUnwrap(fade.fromValue as? NSNumber)
            let to = try XCTUnwrap(fade.toValue as? NSNumber)
            var shape = [fade.duration, from.doubleValue, to.doubleValue]
            for index in 1...2 {
                var coordinates = [Float](repeating: 0, count: 2)
                timing.getControlPoint(at: index, values: &coordinates)
                shape += coordinates.map(Double.init)
            }
            return shape
        }
        func letAnimationsFinish(_ layers: [CALayer]) {
            CATransaction.flush()
            let deadline = Date().addingTimeInterval(2)
            while layers.contains(where: { $0.superlayer != nil }), Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            XCTAssertTrue(layers.allSatisfy { $0.superlayer == nil })
        }

        var departures: [CALayer] = []
        var fades: [[[Double]]] = []
        for view in views {
            CATransaction.begin()
            defer { CATransaction.commit() }
            let outgoing = try row(view, 2)
            XCTAssertTrue(view.runtime.applyListOps("items", [.remove(key: .int(2), at: 2), .insert(at: 2, record: item(300))]))
            view.runtime.animateNextFlush(0.08, curve: curve)
            view.updateNow()
            XCTAssertNil(view.element(id: "row-2"))
            XCTAssertEqual(view.keyedRowGhosts.count, 1)
            let ghost = try XCTUnwrap(view.keyedRowGhosts.first)
            XCTAssertTrue(Renderer.reaches(outgoing, ghost.layer))
            let incoming = try row(view, 300)
            XCTAssertFalse(outgoing === incoming)
            fades.append(try [opacityFade(incoming, LoomKeyedRowGhost.entranceKey), opacityFade(ghost.layer, "retire")])
            departures.append(ghost.layer)
        }
        XCTAssertEqual(fades[0], fades[1])
        letAnimationsFinish(departures)

        departures.removeAll()
        fades.removeAll()
        for view in views {
            CATransaction.begin()
            defer { CATransaction.commit() }
            let outgoing = try row(view, 1)
            XCTAssertTrue(view.runtime.applyListOps("items", [.move(key: .int(1), to: 6, from: 1)]))
            view.runtime.animateNextFlush(0.08, curve: curve)
            view.updateNow()
            let incoming = try row(view, 1)
            XCTAssertFalse(outgoing === incoming)
            fades.append(try [opacityFade(incoming, "loom.listMove.enter"), opacityFade(outgoing, "retire")])
            departures.append(outgoing)
        }
        XCTAssertEqual(fades[0], fades[1])
        letAnimationsFinish(departures)

        for id in [0, 300, 3, 4, 5, 6, 1, 7, 8, 9] {
            let current = try row(recycled, id)
            let expected = try row(baseline, id)
            XCTAssertEqual(current.frame, expected.frame)
            XCTAssertEqual(current.opacity, expected.opacity)
            XCTAssertEqual(current.backgroundColor, expected.backgroundColor)
        }
        for offset: CGFloat in [800, 1600, 0] {
            for view in views {
                let scroll = try XCTUnwrap(view.element(id: "scroll"))
                view.scroll(scroll, toOffset: offset, animated: false)
            }
            XCTAssertEqual(accessibilityLabels(recycled), accessibilityLabels(baseline))
            let id = offset == 0 ? 300 : Int(offset / 20) + 2
            XCTAssertEqual(try row(recycled, id).frame, try row(baseline, id).frame)
        }
        #if DEBUG
        XCTAssertGreaterThan(recycled.renderer.reusedRowLayerAttachments, 0)
        #endif
    }

    private final class RowImages: LoomImageSource {
        private var images: [String: CGImage] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("recycled:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if let image = images[name] {
                update(image, false)
                return nil
            }
            guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let number = Int(name.dropFirst("recycled:".count)) ?? 0
            context.setFillColor(CGColor(srgbRed: CGFloat(number % 255) / 255, green: 0.4, blue: 0.8, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let image = context.makeImage()
            images[name] = image
            update(image, false)
            return nil
        }

        func image(for row: Int) -> CGImage? { images["recycled:\(row)"] }
    }

    private final class TrackingView: NSView {
        private(set) var hosts = 0
        private(set) var unhosts = 0

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            if superview != nil { hosts += 1 } else { unhosts += 1 }
        }
    }

    private final class TrackingMedia: LoomNativeControl {
        let tracking = TrackingView(frame: .zero)
        var view: NSView { tracking }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class MediaHistory {
        private(set) var controls: [String: [TrackingMedia]] = [:]

        func attach(to view: LoomView) {
            view.media = { [weak self] element, _ in
                let control = TrackingMedia()
                self?.controls[element.style.id, default: []].append(control)
                return control
            }
        }

        var counts: [String: [[Int]]] {
            controls.mapValues { $0.map { [$0.tracking.hosts, $0.tracking.unhosts] } }
        }
    }

    func testRecyclesCompatibleLayerTreesWithoutChangingAccessibilityOrder() throws {
        let images = RowImages()
        let source = #"""
        ScrollView {
            List(spacing: 0) {
                for row in range(0, 220) key row {
                    HStack(spacing: 5) {
                        Text("Row \(row)").id("text-\(row)")
                            .accessibility(role: "button", label: "Row \(row)").onTap { }
                        Image("recycled:\(row)").frame(width: 8, height: 8).id("image-\(row)")
                        Media("native").frame(width: 8, height: 8).id("native-\(row)")
                    }.frame(height: 20).fillWidth().background(.card).id("row-\(row)")
                }
            }.id("rows")
        }.frame(width: 250, height: 200).id("scroll")
        """#
        func setup(_ view: LoomView) {
            view.renderMargins = (0, 0)
            view.lazyMargin = 0
            view.lazyKeep = 0.25
            view.coalescesListScrollUpdates = false
            view.preferLayerBackedListRendering()
            view.images = images
            view.mediaFollowsScroll = true
        }
        let recycledHistory = MediaHistory()
        let baselineHistory = MediaHistory()
        let recycled = try makeView(source: source) {
            setup($0)
            recycledHistory.attach(to: $0)
            $0.lazyRowRecyclingKind = { list, item in
                guard list.style.id == "rows", let i = item.asInt else { return nil }
                return i.isMultiple(of: 2) ? "even" : "odd"
            }
        }
        let baseline = try makeView(source: source) {
            setup($0)
            baselineHistory.attach(to: $0)
        }
        let scroll = try XCTUnwrap(recycled.element(id: "scroll"))
        let baselineScroll = try XCTUnwrap(baseline.element(id: "scroll"))
        var seen: [ObjectIdentifier: (index: Int, layer: CALayer, text: TextLayer, image: ImageLayer, native: NSView)] = [:]
        var reused = 0
        for offset in [0, 1, 800, 1600, 2400, 0] {
            let y = CGFloat(offset)
            recycled.scroll(scroll, toOffset: y, animated: false)
            baseline.scroll(baselineScroll, toOffset: y, animated: false)
            for i in (offset / 20)..<(offset / 20 + 10) {
                let row = try XCTUnwrap(recycled.element(id: "row-\(i)"))
                let layer = try XCTUnwrap(row.renderObject as? CALayer)
                let text = try XCTUnwrap(recycled.element(id: "text-\(i)")?.renderObject as? TextLayer)
                let image = try XCTUnwrap(recycled.element(id: "image-\(i)")?.renderObject as? ImageLayer)
                let expectedLayer = try XCTUnwrap(baseline.element(id: "row-\(i)")?.renderObject as? CALayer)
                let expectedText = try XCTUnwrap(baseline.element(id: "text-\(i)")?.renderObject as? TextLayer)
                let expectedImage = try XCTUnwrap(baseline.element(id: "image-\(i)")?.renderObject as? ImageLayer)
                let idTag = "native-\(i)"
                let element = try XCTUnwrap(recycled.element(id: idTag))
                let baselineElement = try XCTUnwrap(baseline.element(id: idTag))
                let native = try XCTUnwrap(recycled.nativeView(for: element))
                let baselineNative = try XCTUnwrap(baseline.nativeView(for: baselineElement))
                XCTAssertTrue(native === recycledHistory.controls[idTag]?.last?.view)
                XCTAssertTrue(baselineNative === baselineHistory.controls[idTag]?.last?.view)
                XCTAssertTrue(native.superview is LoomMediaScrollContainer.Document)
                XCTAssertTrue(baselineNative.superview is LoomMediaScrollContainer.Document)
                XCTAssertEqual(layer.frame, expectedLayer.frame)
                XCTAssertEqual(layer.backgroundColor, expectedLayer.backgroundColor)
                XCTAssertEqual(text.frame, expectedText.frame)
                XCTAssertEqual(text.box.map { $0.string as String }, "Row \(i)")
                XCTAssertEqual(text.box.map { $0.string as String }, expectedText.box.map { $0.string as String })
                XCTAssertEqual(image.key, expectedImage.key)
                let bitmap = try XCTUnwrap(images.image(for: i))
                XCTAssertTrue(image.contents as AnyObject === bitmap)
                XCTAssertTrue(expectedImage.contents as AnyObject === bitmap)
                XCTAssertTrue(text.superlayer === layer)
                let id = ObjectIdentifier(layer)
                if let old = seen[id] {
                    if old.index == i, offset == 1 {
                        XCTAssertTrue(old.native === native)
                    } else if old.index != i {
                        XCTAssertEqual(old.index.isMultiple(of: 2), i.isMultiple(of: 2))
                        XCTAssertTrue(old.text === text)
                        XCTAssertTrue(old.image === image)
                        XCTAssertFalse(old.native === native)
                        XCTAssertNil(old.native.superview)
                        reused += 1
                    }
                }
                seen[id] = (i, layer, text, image, native)
            }
            let actual = accessibilityLabels(recycled)
            XCTAssertEqual(actual, accessibilityLabels(baseline))
            XCTAssertTrue(actual.contains("Row \(offset / 20 + 2)"))
            XCTAssertEqual(recycledHistory.counts, baselineHistory.counts)
        }
        XCTAssertGreaterThan(reused, 0)
        XCTAssertLessThanOrEqual(recycled.renderer.createdLayers, baseline.renderer.createdLayers)
        #if DEBUG
        XCTAssertGreaterThan(recycled.renderer.reusedRowLayerAttachments, 0)
        #endif
    }
}
