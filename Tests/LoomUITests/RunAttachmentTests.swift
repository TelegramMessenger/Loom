import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class AttachmentFixture {
    final class Leaf: LoomAttachmentObserving {
        let view = NSView()
        var states: [LoomAttachmentState] = []
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func attachmentChanged(_ state: LoomAttachmentState) { states.append(state) }
    }

    let view: LoomView
    let scroll: Element
    let layer: ScrollLayer
    private final class Leaves { var values: [Leaf] = [] }
    private let leafStore = Leaves()
    var leaves: [Leaf] { leafStore.values }

    init(host: Int = 4, last: Int = 34, bottom: Bool = false, trim: Bool = false, trimEdge: String? = nil,
         rowTrims: [Int: Int]? = nil, second: Bool = false,
         native: Bool = false, idle: String = "nil", initial: CGFloat = 0, insetTop: CGFloat = 12,
         insetBottom: CGFloat = 17) throws {
        let content = native ? #"Media("leaf").frame(height: 24)"# : ##"Rect().fill("#224466").frame(height: 24).onTap { emit("picked") }"##
        let edge = bottom ? "bottom" : "top"
        let trimArgument = trimEdge.map { ", trimEdge: .\($0)" } ?? ""
        let secondAttachment = second ? """
        if item.host {
            Rect().fill("#6688aa").frame(height: 24).attach(id: 2, through: item.last, edge: .bottom, idle: ["group": "long", "delay": 2.0])
        }
        """ : ""
        let source = """
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    ZStack {
                        Rect().fill("#eeeeee").frame(height: 40).fillWidth()
                        if item.host {
                            \(content).attach(id: 1, through: item.last, edge: .\(edge), trimsBand: \(trim)\(trimArgument), idle: \(idle))
                        }
                        \(secondAttachment)
                    }.fillWidth().bandTrim(item.trim)
                }
            }
        }.fillHeight().id("scroll")
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let size = CGRect(x: 0, y: 0, width: 280, height: 240)
        let view = LoomView(document: doc, frame: size)
        let store = leafStore
        if native {
            view.mediaFollowsScroll = true
            view.media = { _, _ in
                let leaf = Leaf()
                store.values.append(leaf)
                return leaf
            }
        }
        view.runtime.set("items", Self.rows(host: host, last: last, rowTrims: rowTrims))
        view.setScrollInsets(top: insetTop, bottom: insetBottom)
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        self.view = view
        self.scroll = scroll
        layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        if initial != 0 { place(initial) }
    }

    static func rows(host: Int, last: Int, ids: [Int] = Array(0..<80), rowTrims: [Int: Int]? = nil) -> Value {
        let trims = rowTrims ?? [last: 16]
        return .list(ids.map { .record(["id": .int($0), "host": .bool($0 == host), "last": .int(last), "trim": .int(trims[$0] ?? 0)]) })
    }

    func place(_ offset: CGFloat) {
        let delta = offset - scroll.scrollOffset.y
        view.navigateScroll(scroll, by: delta)
    }

    func placement(_ id: Int = 1) throws -> LoomAttachmentLayer {
        try XCTUnwrap(layer.attachments[.int(id)])
    }

    func state(_ id: Int = 1) throws -> LoomAttachmentState {
        try XCTUnwrap(view.attachmentState(id: .int(id), in: scroll))
    }

    func native(_ id: Int = 1) throws -> NSView {
        let element = try XCTUnwrap(try placement(id).element)
        return try XCTUnwrap(view.nativeView(for: element))
    }
}

final class RunAttachmentTests: XCTestCase {
    func testAttachedElementTakesNoRowSpace() throws {
        let fixture = try AttachmentFixture()
        let list = try XCTUnwrap(fixture.view.runtime.lazyForEaches.first)
        XCTAssertEqual(list.rowHeightList[4], 40)
        XCTAssertEqual(list.rowOffsets[5] - list.rowOffsets[4], 40)
        XCTAssertEqual(try fixture.placement().element?.frame.width, 280)
    }

    func testParksAtTopInsetAndIsPushedByRunEnd() throws {
        let fixture = try AttachmentFixture(last: 12)
        fixture.place(280)
        XCTAssertEqual(try fixture.placement().position.y, 292, accuracy: 0.5)
        fixture.place(530)
        XCTAssertEqual(try fixture.placement().position.y, 12 + 13 * 40 - 24, accuracy: 0.5)
    }

    func testBottomEdgeParksAboveBottomInset() throws {
        let fixture = try AttachmentFixture(bottom: true)
        fixture.place(250)
        XCTAssertEqual(try fixture.placement().position.y, 250 + 240 - 17 - 24, accuracy: 0.5)
    }

    func testBandTrimMovesFarEdge() throws {
        let plain = try AttachmentFixture(last: 12)
        let trimmed = try AttachmentFixture(last: 12, trim: true)
        plain.place(525)
        trimmed.place(525)
        XCTAssertEqual(try plain.placement().position.y - trimmed.placement().position.y, 16, accuracy: 0.5)
    }

    func testTopTrimUsesAnUprightEdgeAcrossMembers() throws {
        let fixture = try AttachmentFixture(last: 12, trim: true, trimEdge: "top", rowTrims: [4: 80, 5: 7, 12: 16])
        XCTAssertEqual(try fixture.placement().position.y, 219, accuracy: 0.5)
        fixture.place(525)
        XCTAssertEqual(try fixture.placement().position.y, 508, accuracy: 0.5)
    }

    func testLegacyBandTrimFramesAreUnchanged() throws {
        let untrimmed = try AttachmentFixture(last: 12)
        let legacy = try AttachmentFixture(last: 12, trim: true)
        let bottom = try AttachmentFixture(last: 12, trimEdge: "bottom")
        for (fixture, expected) in [(untrimmed, CGFloat(508)), (legacy, 492), (bottom, 492)] {
            fixture.place(525)
            let layer = try fixture.placement()
            XCTAssertEqual(layer.frame.minY, expected, accuracy: 0.5)
            XCTAssertTrue(layer.animationKeys()?.isEmpty ?? true)
        }
    }

    func testMeasuredMediaSuppliesHeightAndBandTrimInTheSameLayout() throws {
        let fixture = try measuredAttachmentFixture()
        let view = fixture.view
        var height: CGFloat = 60
        var trim: CGFloat? = 13
        view.mediaMeasureWithBandTrim = { element, width in
            guard element.style.image == "row2" else { return nil }
            return .init(size: CGSize(width: width / 2, height: height), bandTrim: width == 280 ? trim : 30)
        }
        func assertLayout(height: CGFloat, trim: CGFloat) throws {
            let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
            XCTAssertEqual(list.rowHeightList[2], height)
            let placement = try XCTUnwrap(fixture.layer.attachments[.string("band")])
            XCTAssertEqual(placement.position.y, list.rowOffsets[2] + trim, accuracy: 0.5)
        }
        try assertLayout(height: 60, trim: 13)

        height = 71
        trim = 21
        view.invalidateMedia { $0 == "row2" }
        try assertLayout(height: 71, trim: 21)

        trim = 0
        view.invalidateMedia { $0 == "row2" }
        try assertLayout(height: 71, trim: 0)

        trim = .infinity
        view.invalidateMedia { $0 == "row2" }
        try assertLayout(height: 71, trim: 4)

        view.mediaMeasureWithBandTrim = nil
        try assertLayout(height: 40, trim: 4)
    }

    func testLegacyMediaMeasurementAndAttachmentFramesAreUnchanged() throws {
        let fixture = try measuredAttachmentFixture()
        let view = fixture.view
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let placement = try XCTUnwrap(fixture.layer.attachments[.string("band")])
        let leaf = try XCTUnwrap(view.element(id: "row2"))
        let native = try XCTUnwrap(view.nativeView(for: leaf))
        XCTAssertEqual(Array(list.rowHeightList.prefix(5)), [40, 40, 40, 40, 40])
        XCTAssertEqual(native.frame, CGRect(x: 0, y: 80, width: 280, height: 40))
        XCTAssertEqual(placement.frame.minY, 84, accuracy: 0.5)
        XCTAssertTrue(placement.animationKeys()?.isEmpty ?? true)
    }

    private func measuredAttachmentFixture() throws -> (view: LoomView, layer: ScrollLayer) {
        let source = """
        meta structuralAnimation = 0
        state rows = [0, 1, 2, 3, 4, 5, 6]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    ZStack(alignment: .topLeading) {
                        Media("row\\(row)").id("row\\(row)")
                        if row == 2 {
                            Rect().frame(width: 24, height: 24).attach(id: "band", through: 4, edge: .top, floating: false, trimsBand: true, trimEdge: .top)
                        }
                    }.fillWidth().bandTrim(row == 2 ? 4 : 0)
                }
            }
        }.fillHeight().id("scroll")
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 280, height: 240),
                            media: { _, _ in AttachmentFixture.Leaf() }, rendersInitially: false)
        view.mediaFollowsScroll = true
        view.mediaMeasure = { _, width in CGSize(width: width, height: 40) }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        return (view, try XCTUnwrap(scroll.renderObject as? ScrollLayer))
    }

    func testOverlappingRunsOnTwoEdges() throws {
        let fixture = try AttachmentFixture(second: true)
        fixture.place(410)
        XCTAssertEqual(try fixture.placement().position.y, 422, accuracy: 0.5)
        XCTAssertEqual(try fixture.placement(2).position.y, 609, accuracy: 0.5)
        XCTAssertEqual(fixture.layer.attachmentOverlay?.sublayers?.count, 2)
    }

    func testFirstFrameAtAnchorPlacesAttachment() throws {
        let fixture = try AttachmentFixture()
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .row(key: .int(28), offsetFromInsetEdge: 40, edge: .top)) {}
        XCTAssertTrue(try fixture.state().parked)
        XCTAssertEqual(try fixture.placement().position.y - fixture.scroll.scrollOffset.y, 12, accuracy: 0.5)
    }

    func testIdentityKeptAcrossReload() throws {
        let fixture = try AttachmentFixture(native: true, initial: 220)
        let leaf = try fixture.native()
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .none) {
            fixture.view.runtime.set("items", AttachmentFixture.rows(host: 4, last: 35))
        }
        XCTAssertTrue(try fixture.native() === leaf)
        XCTAssertEqual(fixture.leaves.count, 1)
    }

    func testHostChangeOnPrependAdoptsNativeLeaf() throws {
        let fixture = try AttachmentFixture(host: 0, native: true, initial: 250)
        let leaf = try fixture.native()
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .row(key: .int(9), offsetFromInsetEdge: 110, edge: .top)) {
            fixture.view.runtime.set("items", AttachmentFixture.rows(host: -5, last: 34, ids: Array(-5..<80)))
        }
        XCTAssertTrue(try fixture.native() === leaf)
        XCTAssertEqual(fixture.leaves.count, 1)
        XCTAssertTrue(leaf.layer?.animationKeys()?.isEmpty ?? true)
    }

    func testHostChangeOnAppendAdoptsNativeLeaf() throws {
        let fixture = try AttachmentFixture(host: 4, native: true, initial: 390)
        let leaf = try fixture.native()
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .none) {
            fixture.view.runtime.set("items", AttachmentFixture.rows(host: 7, last: 81, ids: Array(0..<82)))
        }
        XCTAssertTrue(try fixture.native() === leaf)
        XCTAssertEqual(fixture.leaves.count, 1)
        XCTAssertTrue(leaf.layer?.animationKeys()?.isEmpty ?? true)
    }

    func testHostRowRetainedWhileRunVisible() throws {
        let fixture = try AttachmentFixture(host: 0, last: 74, native: true)
        let leaf = try fixture.native()
        fixture.place(2_600)
        let list = try XCTUnwrap(fixture.view.runtime.lazyForEaches.first)
        XCTAssertTrue(list.isLazyRowRealized(0))
        XCTAssertTrue(try fixture.native() === leaf)
    }

    func testObserverReceivesDistanceOnEachStep() throws {
        let fixture = try AttachmentFixture(native: true, initial: 250)
        let leaf = try XCTUnwrap(fixture.leaves.first)
        let previous = leaf.states.count
        fixture.place(270)
        fixture.place(310)
        XCTAssertEqual(leaf.states.count, previous + 2)
        XCTAssertEqual(leaf.states.last?.distance, try fixture.state().distance)
    }

    func testResidualIsComposedNotNegated() throws {
        let fixture = try AttachmentFixture(last: 14, native: true, initial: 320)
        fixture.layer.addResidual(y: 250, curve: .timed(.named("linear"), duration: 0.3, delay: 0), offset: 320)
        let attachment = try fixture.placement()
        let track = try XCTUnwrap(attachment.animation(forKey: LoomAttachmentLayer.positionKey) as? CAKeyframeAnimation)
        let points = try XCTUnwrap(track.values as? [NSValue]).map { $0.pointValue.y }
        XCTAssertEqual(try XCTUnwrap(points.first), -160, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(points.last), 0, accuracy: 0.01)
        let native = try fixture.native()
        XCTAssertNotNil(native.layer?.animation(forKey: LoomAttachmentLayer.positionKey))
    }

    func testNativeMountedDuringPassCopiesActiveFade() throws {
        let document = try LoomCompiler.compile("""
            state items = []
            state mountsLeaf = false
            ScrollView {
                List(spacing: 0) {
                    for item in items key item.id {
                        ZStack {
                            Rect().frame(height: 40).fillWidth()
                            if item.host {
                                ZStack {
                                    Rect().frame(height: 24).fillWidth()
                                    if mountsLeaf { Media("leaf").frame(height: 24) }
                                }.attach(id: 1, through: item.last, edge: .top)
                            }
                        }.fillWidth()
                    }
                }
            }.fillHeight().id("scroll")
            """)
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 280, height: 240))
        var leaf: AttachmentFixture.Leaf?
        view.media = { _, _ in
            let control = AttachmentFixture.Leaf()
            leaf = control
            return control
        }
        view.content.speed = 0
        view.content.timeOffset = 1_000
        view.runtime.set("items", AttachmentFixture.rows(host: -1, last: 5))
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)

        let motion = LoomViewportMotion(curve: .coreAnimation { correction in
            XCTAssertNotNil(CATransaction.completionBlock())
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(point: .zero)
            animation.duration = 5
            return animation
        }, duration: 5)
        CATransaction.begin()
        defer { CATransaction.commit() }
        view.applyAnchored(in: scroll, anchor: .none, motion: motion) {
            view.runtime.set("items", AttachmentFixture.rows(host: 0, last: 5))
        }
        let placement = try XCTUnwrap(layer.attachments[.int(1)])
        let key = LoomAttachmentLayer.passOpacityKey
        let fade = try XCTUnwrap(placement.animation(forKey: key) as? CABasicAnimation)
        XCTAssertNil(leaf)
        view.content.timeOffset += 2
        XCTAssertEqual(placement.convertTime(CACurrentMediaTime(), from: nil) - fade.beginTime, 2, accuracy: 0.001)

        view.runtime.set("mountsLeaf", .bool(true))
        view.updateNow()
        XCTAssertTrue(layer.attachments[.int(1)] === placement)
        let backing = try XCTUnwrap(leaf?.view.layer)
        let copy = try XCTUnwrap(backing.animation(forKey: key) as? CABasicAnimation)
        XCTAssertEqual(copy.fromValue as? NSNumber, fade.fromValue as? NSNumber)
        XCTAssertEqual(copy.toValue as? NSNumber, fade.toValue as? NSNumber)
        XCTAssertEqual(copy.duration, fade.duration)
        XCTAssertEqual(backing.convertTime(copy.beginTime, to: nil), placement.convertTime(fade.beginTime, to: nil), accuracy: 0.001)
    }

    func testIncrementalMovesPatchTheRunAndKeepTheLeaf() throws {
        let fixture = try AttachmentFixture(host: 4, last: 20, trim: true, native: true, initial: 250)
        let leaf = try fixture.native()
        XCTAssertTrue(fixture.view.runtime.applyListOps("items", [
            .move(key: .int(4), to: 1, from: 4),
            .patch(key: .int(20), fields: ["trim": .int(8)], at: 20)
        ]))
        fixture.view.updateNow()
        let list = try XCTUnwrap(fixture.view.runtime.lazyForEaches.first)
        XCTAssertEqual(list.attachmentRows?[1]?.attachments.first?.id, .int(1))
        XCTAssertEqual(list.attachmentRows?[20]?.bandTrim, 8)
        XCTAssertTrue(try fixture.native() === leaf)
    }

    func testGlideReissueCarriesTheSameSamplesOnTheNativeLayer() throws {
        let fixture = try AttachmentFixture(host: 4, last: 14, native: true)
        let layer = fixture.layer
        let start = layer.localTime
        for (times, offsets) in [
            ([start, start + 0.02, start + 0.04], [CGFloat(0), 200, 650]),
            ([start + 0.04, start + 0.06], [CGFloat(650), 710])
        ] {
            layer.issueGlide(LoomGlideTrack(times: times, offsets: offsets, position: layer.content.position.y, interpolates: true))
            let placement = try fixture.placement()
            let solve = try XCTUnwrap(placement.solve)
            let animation = try XCTUnwrap(placement.animation(forKey: LoomAttachmentLayer.positionKey) as? CAKeyframeAnimation)
            let actual = try XCTUnwrap(animation.values as? [NSValue])
            for (index, offset) in offsets.enumerated() {
                XCTAssertEqual(placement.position.y + actual[index].pointValue.y, solve.y(atOffset: offset), accuracy: 0.01)
            }
            let leaf = try XCTUnwrap(try fixture.native().layer)
            let own = try XCTUnwrap(leaf.animation(forKey: LoomAttachmentLayer.positionKey) as? CAKeyframeAnimation)
            XCTAssertEqual(actual, own.values as? [NSValue])
            XCTAssertEqual(placement.convertTime(animation.beginTime, to: nil), leaf.convertTime(own.beginTime, to: nil), accuracy: 0.001)
        }
        layer.dropGlide()
        XCTAssertNil(try fixture.native().layer?.animation(forKey: LoomAttachmentLayer.positionKey))
    }

    func testDocumentWithoutAttachRendersIdentically() throws {
        let existing = StickyHeaderTests()
        let rows = StickyHeaderTests.rows(sections: 12)
        let (view, window) = try existing.make(rows)
        defer { window.close() }
        view.setDeveloperRasterScale(1)
        XCTAssertFalse(view.renderer.attachmentsActive)

        func layerDump(_ layer: CALayer, depth: Int = 0) -> [String] {
            let frame = layer.frame
            let keys = (layer.animationKeys() ?? []).sorted().joined(separator: ",")
            let line = String(repeating: " ", count: depth)
                + [frame.minX, frame.minY, frame.width, frame.height, layer.zPosition, CGFloat(layer.opacity)]
                    .map { String(format: "%g", Double($0)) }.joined(separator: " ")
                + (keys.isEmpty ? "" : " " + keys)
            return [line] + (layer.sublayers ?? []).flatMap { layerDump($0, depth: depth + 1) }
        }
        var actual: [String] = []
        for offset: CGFloat in [100, 235, 260] {
            existing.scroll(view, to: offset)
            actual += ["@\(Int(offset))"] + layerDump(view.renderer.root)
        }
        view.structuralAnimation = 0.25
        guard case var .list(items) = rows else { return XCTFail() }
        items.insert(.record(["id": .int(-5), "c": .string("#000000"), "h": .double(44), "header": .bool(false)]), at: 9)
        view.runtime.set("items", .list(items))
        view.updateNow()
        actual += ["@insert"] + layerDump(view.renderer.root)
        XCTAssertEqual(actual.joined(separator: "\n"), Self.stickyGoldenAtC6f207d)
    }

    func testCompilerRejectsAttachmentOutsideRow() {
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().attach(id: 1, through: 2)"))
    }

    func testCompilerRequiresALazyVerticalListInAVerticalScroll() {
        let rows = """
        for row in range(3) key row {
            ZStack {
                Rect()
                Rect().attach(id: row, through: row)
            }
        }
        """
        for source in [
            "List { \(rows) }",
            "ScrollView(.horizontal) { List { \(rows) } }",
            "ScrollView { List(.horizontal) { \(rows) } }",
            "ScrollView { LazyGrid(columns: 2) { \(rows) } }",
            "ScrollView { List { Rect().attach(id: 1, through: 2) } }",
        ] {
            XCTAssertThrowsError(try LoomCompiler.compile(source)) {
                XCTAssertTrue(String(describing: $0).contains("only inside a lazy List row under a ScrollView"), "\($0)")
            }
        }
    }

    func testAttachDocumentationListsBothSignatures() throws {
        let entries = LoomDocCatalog.modifierEntries.filter { $0.name == "attach" }
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertTrue(entry.signature.contains(".attach(joint:"))
        XCTAssertTrue(entry.signature.contains(".attach(id:through:"))
        XCTAssertTrue(entry.signature.contains("trimEdge:"))
    }

    private static let stickyGoldenAtC6f207d = """
        @100
        0 0 400 600 0 1
         0 0 400 600 0 1
          0 -100 400 2440 0 1
           0 100 400 30 1 1
           0 30 400 44 0 1
           0 74 400 44 0 1
           0 118 400 44 0 1
           0 162 400 44 0 1
           0 206 400 44 0 1
           0 250 400 30 0 1
           0 280 400 44 0 1
           0 324 400 44 0 1
           0 368 400 44 0 1
           0 412 400 44 0 1
           0 456 400 44 0 1
           0 500 400 30 0 1
           0 530 400 44 0 1
           0 574 400 44 0 1
           0 618 400 44 0 1
           0 662 400 44 0 1
           0 706 400 44 0 1
           0 750 400 30 0 1
           0 780 400 44 0 1
           0 824 400 44 0 1
           0 868 400 44 0 1
          395 25 3 148 0 0
        @235
        0 0 400 600 0 1
         0 0 400 600 0 1
          0 -235 400 2440 0 1
           0 220 400 30 1 1
           0 30 400 44 0 1
           0 74 400 44 0 1
           0 118 400 44 0 1
           0 162 400 44 0 1
           0 206 400 44 0 1
           0 250 400 30 0 1
           0 280 400 44 0 1
           0 324 400 44 0 1
           0 368 400 44 0 1
           0 412 400 44 0 1
           0 456 400 44 0 1
           0 500 400 30 0 1
           0 530 400 44 0 1
           0 574 400 44 0 1
           0 618 400 44 0 1
           0 662 400 44 0 1
           0 706 400 44 0 1
           0 750 400 30 0 1
           0 780 400 44 0 1
           0 824 400 44 0 1
           0 868 400 44 0 1
           0 912 400 44 0 1
           0 956 400 44 0 1
           0 1000 400 30 0 1
          395 58 3 148 0 0
        @260
        0 0 400 600 0 1
         0 0 400 600 0 1
          0 -260 400 2440 0 1
           0 0 400 30 0 1
           0 30 400 44 0 1
           0 74 400 44 0 1
           0 118 400 44 0 1
           0 162 400 44 0 1
           0 206 400 44 0 1
           0 260 400 30 1 1
           0 280 400 44 0 1
           0 324 400 44 0 1
           0 368 400 44 0 1
           0 412 400 44 0 1
           0 456 400 44 0 1
           0 500 400 30 0 1
           0 530 400 44 0 1
           0 574 400 44 0 1
           0 618 400 44 0 1
           0 662 400 44 0 1
           0 706 400 44 0 1
           0 750 400 30 0 1
           0 780 400 44 0 1
           0 824 400 44 0 1
           0 868 400 44 0 1
           0 912 400 44 0 1
           0 956 400 44 0 1
           0 1000 400 30 0 1
          395 64 3 148 0 0
        @insert
        0 0 400 600 0 1
         0 0 400 600 0 1
          0 -260 400 2484 0 1
           0 0 400 30 0 1
           0 30 400 44 0 1
           0 74 400 44 0 1
           0 118 400 44 0 1
           0 162 400 44 0 1
           0 206 400 44 0 1
           0 260 400 30 1 1
           0 280 400 44 0 1
           0 324 400 44 0 1
           0 412 400 44 0 1 position
           0 456 400 44 0 1 position
           0 500 400 44 0 1 position
           0 544 400 30 0 1 position
           0 574 400 44 0 1 position
           0 618 400 44 0 1 position
           0 662 400 44 0 1 position
           0 706 400 44 0 1 position
           0 750 400 44 0 1 position
           0 794 400 30 0 1 position
           0 824 400 44 0 1 position
           0 868 400 44 0 1 position
           0 912 400 44 0 1
           0 956 400 44 0 1
           0 1000 400 44 0 1
           0 1044 400 30 0 1
           0 368 400 44 0 1 appear
          395 63 3 145 0 0
        """
}
