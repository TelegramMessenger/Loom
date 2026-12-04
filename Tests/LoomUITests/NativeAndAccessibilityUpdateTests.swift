import AppKit
import CoreFoundation
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class NativeAndAccessibilityUpdateTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows.removeAll()
        super.tearDown()
    }

    private func makeView(_ source: String, configure: (LoomView) -> Void) throws -> LoomView {
        let frame = CGRect(x: 0, y: 0, width: 250, height: 200)
        let view = LoomView(document: try document(source), frame: frame, trust: .app, rendersInitially: false)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        configure(view)
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private final class Control: LoomNativeControl {
        let view = NSView()
        let changed: (Value) -> Void
        var feedback: [String] = []
        var placements = 0

        init(changed: @escaping (Value) -> Void) { self.changed = changed }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            feedback.append(element.style.accessibilityValue.text)
        }

        func frame(for rect: CGRect) -> CGRect {
            placements += 1
            return rect
        }
    }

    private func document(_ source: String) throws -> Document {
        try Document(data: LoomCompiler.compile(source).encoded())
    }

    func testNativeContentUpdatesOnlyForSelectedChangesAndStillMovesWithScroll() throws {
        var controls: [String: Control] = [:]
        let view = try makeView("""
        state feedback = "idle"
        state height = 40
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(height: 40)
                Media("first").frame(width: 40, height: height).id("first").accessibility(value: feedback)
                Media("second").frame(width: 40, height: 40).id("second")
                Rect().frame(height: 600)
            }
        }.fillWidth().fillHeight().id("scroll")
        """) { view in
            view.mediaFollowsScroll = false
            view.hostedViewsFollowScroll = false
            view.updatesNativeControlOnlyWhenChanged = { $0.style.id == "first" }
            view.media = { element, changed in
                let control = Control(changed: changed)
                controls[element.style.id] = control
                return control
            }
        }
        let first = try XCTUnwrap(controls["first"])
        let second = try XCTUnwrap(controls["second"])
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        XCTAssertEqual(first.feedback, ["idle"])
        let frame = first.view.frame
        first.feedback.removeAll()
        second.feedback.removeAll()

        view.scroll(scroll, by: 20)
        XCTAssertEqual(scroll.scrollOffset.y, 20)
        XCTAssertNotEqual(first.view.frame.origin, frame.origin)
        XCTAssertTrue(first.feedback.isEmpty)
        XCTAssertEqual(second.feedback.count, 1)

        view.runtime.set("feedback", .string("loading"))
        view.updateNow()
        XCTAssertEqual(first.feedback, ["loading"])
        view.runtime.set("height", .int(50))
        view.updateNow()
        XCTAssertEqual(first.view.frame.height, 50)
        XCTAssertEqual(first.feedback, ["loading", "loading"])
        first.changed(.null)
        view.updateNow()
        XCTAssertEqual(first.feedback.count, 3)
        view.replaceTheme(.dark)
        XCTAssertEqual(first.feedback.count, 4)
        view.updateNow()
        XCTAssertEqual(first.feedback.count, 4)
    }

    func testOffscreenPrefetchDoesNotUpdateMountedNativeContent() throws {
        var frames: [() -> Void] = []
        var controls: [String: Control] = [:]
        let view = try makeView(#"""
        ScrollView {
            List(spacing: 0) {
                for row in range(0, 100) key row {
                    Media("row-\(row)").frame(width: 40, height: 20).id("row-\(row)")
                }
            }.id("rows")
        }.fillWidth().fillHeight()
        """#) { view in
            view.runtime.rowHeightHint = { _, _ in 20 }
            view.budgetsLazyListPrefetch = { $0.style.id == "rows" }
            view.lazyPrefetchClock = { 10 }
            view.scheduleLazyPrefetchFrame = { frames.append($0) }
            view.scheduleLazyPrefetchWake = { $0() }
            view.updatesNativeControlOnlyWhenChanged = { $0.kind == .media }
            view.media = { element, changed in
                let control = Control(changed: changed)
                controls[element.style.id] = control
                return control
            }
        }
        let loop = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let visible = try XCTUnwrap(controls["row-0"])
        let rows = loop.children.count
        let initialUpdates = visible.feedback.count
        try XCTUnwrap(frames.first)()
        XCTAssertGreaterThan(loop.children.count, rows)
        XCTAssertEqual(visible.feedback.count, initialUpdates)
    }

    func testNativeContentKeysIgnoreScrollGeometryAndEqualRebuiltFeedback() throws {
        var controls: [String: Control] = [:]
        let view = try makeView(#"""
        state pose = 0.0
        state feedback = "idle"
        state revision = 0
        ScrollView {
            VStack(spacing: 0) {
                for row in [1, 2] key row {
                    Media("media-\(row)").frame(width: 41, height: 41)
                        .offset(y: pose).accessibility(value: ["state": row == 1 ? feedback : "idle"])
                        .id("media-\(row)")
                }
                Rect().frame(height: 600)
            }
        }.fillWidth().fillHeight().id("scroll")
        """#) { view in
            view.mediaFollowsScroll = true
            view.updatesNativeContentOnScroll = false
            view.updatesNativeControlOnlyWhenChanged = { $0.kind == .media }
            view.nativeControlContentKey = { [weak view] element in
                .list([.string(element.style.image), element.style.accessibilityValue, view?.runtime.value(of: "revision") ?? .null])
            }
            view.media = { element, changed in
                let control = Control(changed: changed)
                controls[element.style.id] = control
                return control
            }
        }
        let first = try XCTUnwrap(controls["media-1"])
        let second = try XCTUnwrap(controls["media-2"])
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        first.feedback.removeAll()
        second.feedback.removeAll()
        for step in 1...8 {
            view.runtime.set("pose", .double(Double(step) / 3))
            view.scroll(scroll, by: 1.25)
        }
        XCTAssertEqual(scroll.scrollOffset.y, 10, accuracy: 0.01)
        XCTAssertTrue(first.feedback.isEmpty)
        XCTAssertTrue(second.feedback.isEmpty)

        view.runtime.set("feedback", .string("loading"))
        view.scroll(scroll, by: 1.25)
        XCTAssertEqual(first.feedback.count, 1)
        XCTAssertTrue(second.feedback.isEmpty)
        view.runtime.set("revision", .int(1))
        view.scroll(scroll, by: 1.25)
        XCTAssertEqual(first.feedback.count, 2)
        XCTAssertEqual(second.feedback.count, 1)
    }

    func testIncrementalNativeSyncVisitsOnlyChangedHostedControls() throws {
        var reads: [String] = []
        var controls: [String: Control] = [:]
        var revision = 0
        let view = try makeView(#"""
        state rows = range(0, 55)
        state first = "idle"
        state second = "idle"
        state firstHeight = 3.0
        state shift = 0
        ScrollView {
            VStack(spacing: 0) {
                for row in rows key row {
                    ZStack {
                        Media("row-\(row)").frame(width: 40, height: row == 0 ? firstHeight : 3).id("row-\(row)")
                            .accessibility(value: row == 0 ? first : (row == 1 ? second : "idle"))
                    }.frame(width: 40, height: 3).background(.surface).offset(x: row == 2 ? shift : 0)
                }
                Rect().frame(height: 600)
            }
        }.fillWidth().fillHeight().id("scroll")
        """#) { view in
            view.mediaFollowsScroll = true
            view.updatesNativeContentOnScroll = false
            view.nativesFollowPaintOrder = true
            view.updatesNativeControlOnlyWhenChanged = { $0.kind == .media }
            view.nativeControlContentKey = { element in
                let id = element.style.id
                reads.append(id)
                return .list([element.style.accessibilityValue, .int(id == "row-3" ? revision : 0)])
            }
            view.incrementallyUpdatesScrollHostedNatives = true
            view.media = { element, changed in
                let control = Control(changed: changed)
                controls[element.style.id] = control
                return control
            }
        }
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        XCTAssertEqual(controls.count, 55)
        XCTAssertEqual(view.natives.count, 55)
        let initialPlacements = controls.values.reduce(0) { $0 + $1.placements }
        reads.removeAll()
        for _ in 0..<4 { view.scroll(scroll, by: 1) }
        XCTAssertEqual(scroll.scrollOffset.y, 4)
        XCTAssertTrue(reads.isEmpty)
        XCTAssertEqual(controls.values.reduce(0) { $0 + $1.placements }, initialPlacements)

        view.runtime.set("first", .string("loading"))
        view.runtime.set("second", .string("done"))
        view.updateNow()
        XCTAssertEqual(reads.sorted(), ["row-0", "row-1"])
        XCTAssertEqual(controls.values.reduce(0) { $0 + $1.placements }, initialPlacements + 2)
        XCTAssertEqual(controls["row-0"]?.feedback.last, "loading")
        XCTAssertEqual(controls["row-1"]?.feedback.last, "done")
        reads.removeAll()
        view.runtime.set("firstHeight", .double(3.05))
        view.updateNow()
        XCTAssertEqual(reads, ["row-0"])
        XCTAssertEqual(controls["row-0"]?.feedback.count, 3)
        reads.removeAll()
        let moved = try XCTUnwrap(controls["row-2"])
        let origin = moved.view.frame.origin
        view.runtime.set("shift", .int(12))
        view.updateNow()
        XCTAssertEqual(reads, ["row-2"])
        XCTAssertEqual(moved.view.frame.minX, origin.x + 12, accuracy: 0.01)
        XCTAssertEqual(moved.feedback.count, 1)

        reads.removeAll()
        revision = 1
        view.invalidateNativeControlContent(for: try XCTUnwrap(view.element(id: "row-3")))
        view.updateNow()
        XCTAssertEqual(reads, ["row-3"])
        XCTAssertEqual(controls["row-3"]?.feedback.count, 2)

        reads.removeAll()
        let removed = try XCTUnwrap(controls["row-54"])
        view.runtime.set("rows", .list(((0..<54).map { .int($0) }) + [.int(55)]))
        view.updateNow()
        XCTAssertEqual(reads, ["row-55"])
        XCTAssertNil(removed.view.superview)
        XCTAssertNotNil(controls["row-55"]?.view.superview)
        XCTAssertEqual(view.natives.count, 55)
        reads.removeAll()
        view.incrementallyUpdatesScrollHostedNatives = false
        view.updateNow()
        XCTAssertEqual(reads.count, 55)
    }

    func testAccessibilityReusesOneCollectionForRepeatedQueriesAndRefreshesAfterChanges() throws {
        let picture = Control(changed: { _ in })
        let view = try makeView("""
        state showPicture = true
        VStack(spacing: 4) {
            if showPicture { Media("picture").frame(width: 40, height: 40).id("picture") }
            Text("First")
            if !showPicture { Button("Save") {} }
        }.accessibility(label: "Actions", role: "groupWithChildren")
        """) { $0.media = { _, _ in picture } }
        let group = try XCTUnwrap(view.accessibilityChildren()?.first as? LoomAccessibilityElement)
        let cached = try XCTUnwrap(view.accessibilityCollection)
        let hosted = try XCTUnwrap(view.element(id: "picture"))
        for _ in 0..<35 {
            XCTAssertEqual(group.accessibilityChildren()?.count, 2)
            XCTAssertTrue(view.accessibilityCollection === cached)
        }

        var registered: [Element] = []
        let root = view.collectAccessibilityChildren { native, element in
            XCTAssertTrue(native === picture.view)
            registered.append(element)
        }
        XCTAssertTrue(root.first as? LoomAccessibilityElement === group)
        XCTAssertEqual(registered.count, 1)
        XCTAssertTrue(registered.first === hosted)
        XCTAssertTrue(view.accessibilityCollection === cached)

        view.runtime.set("showPicture", .bool(false))
        view.updateNow()
        let children = try XCTUnwrap(group.accessibilityChildren())
        XCTAssertEqual(children.compactMap { ($0 as? LoomAccessibilityElement)?.label }, ["First", "Save"])
        XCTAssertFalse(children.contains { ($0 as? NSView) === picture.view })
        let updated = try XCTUnwrap(view.accessibilityCollection)
        XCTAssertFalse(updated === cached)
        _ = view.collectAccessibilityChildren { _, _ in XCTFail("Removed native view was registered again") }

        CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0, false)
        _ = view.accessibilityChildren()
        XCTAssertFalse(view.accessibilityCollection === updated)
    }

    func testAccessibilityCollectionFilledBeforeWaitingExpiresOnWake() throws {
        let view = try makeView(#"Text("Row")"#) { _ in }
        CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0, false)
        view.invalidateAccessibilityCollection()
        let runLoop = CFRunLoopGetMain()
        let mode = CFRunLoopMode(rawValue: "LoomAccessibilityWakeTest" as CFString)
        var checkedWake = false
        let wake = try XCTUnwrap(CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 30, 0, 0, 0) { _ in
            checkedWake = true
            XCTAssertNil(view.accessibilityCollection)
            CFRunLoopStop(runLoop)
        })
        let before = try XCTUnwrap(CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            _ = view.collectAccessibilityChildren(registeringNative: nil)
            XCTAssertNotNil(view.accessibilityCollection)
            CFRunLoopTimerSetNextFireDate(wake, CFAbsoluteTimeGetCurrent())
        })
        CFRunLoopAddObserver(runLoop, before, mode)
        CFRunLoopAddTimer(runLoop, wake, mode)
        defer {
            CFRunLoopObserverInvalidate(before)
            CFRunLoopTimerInvalidate(wake)
        }
        CFRunLoopRunInMode(mode, 1, false)
        XCTAssertTrue(checkedWake)
    }

    func testDynamicAccessibilityRowPolicyIsReadAgainInTheSameTurn() throws {
        let model = NSObject()
        var includesRow = true
        let view = try makeView("""
        VStack {
            Text("Row").id("row").accessibility(role: "group")
        }
        """) { view in
            view.usesAccessibilityRowProxy = { $0.style.id == "row" }
            view.accessibilityRowProxyPolicy = { ("row", includesRow, model) }
        }
        XCTAssertEqual(view.accessibilityChildren()?.count, 1)
        includesRow = false
        XCTAssertEqual(view.accessibilityChildren()?.count, 0)
        includesRow = true
        XCTAssertEqual(view.accessibilityChildren()?.count, 1)
    }

    #if DEBUG
    func testInitSignpostOwnerUsesDocumentNameAndPerViewID() throws {
        let titled = try document("""
        title "Example"
        Text("Hi").id("root")
        """)
        let untitled = try document(#"Text("Hi").id("root")"#)
        let named = try document("""
        title "Example"
        meta signpostOwner = "custom"
        Text("Hi").id("root")
        """)
        let first = UUID()
        let second = UUID()
        XCTAssertEqual(LoomView.signpostOwner(named, viewID: first), "custom/\(first.uuidString)")
        XCTAssertEqual(LoomView.signpostOwner(titled, viewID: first), "Example/\(first.uuidString)")
        XCTAssertEqual(LoomView.signpostOwner(untitled, viewID: second), "root/\(second.uuidString)")
        XCTAssertNotEqual(LoomView.signpostOwner(titled, viewID: first), LoomView.signpostOwner(titled, viewID: second))
    }
    #endif
}
