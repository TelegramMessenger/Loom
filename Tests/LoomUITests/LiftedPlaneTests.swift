import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

private final class LiftedPlaneFillControl: LoomNativeControl {
    let view = NSView()
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class LiftedPlaneTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var media: [String: LiftedPlaneFillControl] = [:]

    private final class Clock {
        var time = 100.0
        var work: [(Double, () -> Void)] = []

        func install(on view: LoomView) {
            view.attachmentClock = { self.time }
            view.scheduleScrollCompletion = { delay, run in self.work.append((self.time + delay, run)) }
        }

        func advance(_ interval: Double) {
            let target = time + interval
            while let index = work.indices.min(by: { work[$0].0 < work[$1].0 }), work[index].0 <= target {
                let next = work.remove(at: index)
                time = next.0
                next.1()
            }
            time = target
        }
    }

    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        media = [:]
        super.tearDown()
    }

    private func makeView(_ source: String, lifts: Bool = true, followsRow: Bool = true,
                          size: NSSize = NSSize(width: 300, height: 400), trust: LoomTrust = .app) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, trust: trust)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(origin: .zero, size: size), trust: trust)
        view.mediaFollowsScroll = true
        view.liftsContentOverMedia = lifts
        view.liftedContentFollowsRow = followsRow
        view.media = { [weak self] e, _ in
            let control = LiftedPlaneFillControl()
            self?.media[e.style.image] = control
            return control
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private func document(_ view: LoomView) throws -> LoomMediaScrollContainer.Document {
        let scroll = try XCTUnwrap(view.firstScroll())
        return try XCTUnwrap(view.mediaContainers[ObjectIdentifier(scroll)]).document
    }

    private func isDescendant(_ layer: CALayer, of top: CALayer) -> Bool {
        var current: CALayer? = layer
        while let candidate = current {
            if candidate === top { return true }
            current = candidate.superlayer
        }
        return false
    }

    private func anchor(_ view: LoomView, _ id: String) throws -> LoomRaisedAnchor {
        let element = try XCTUnwrap(view.element(id: id))
        return try XCTUnwrap(view.renderer.scrollRaised[ObjectIdentifier(element)])
    }

    private func layer(_ view: LoomView, _ id: String) throws -> CALayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer)
    }

    private func stampedLayers(_ view: LoomView) -> [LoomLayer] {
        var found: [LoomLayer] = []
        func visit(_ layer: CALayer) {
            if let loom = layer as? LoomLayer, let stamps = loom.liftStamps, !stamps.isEmpty { found.append(loom) }
            for child in layer.sublayers ?? [] { visit(child) }
        }
        if let root = view.layer { visit(root) }
        return found
    }

    private func liftMirrors(_ layer: CALayer) -> [String] {
        (layer.animationKeys() ?? []).filter { $0.hasPrefix(LoomRaisedFollow.keyPrefix) }
    }

    private func index(_ view: NSView, in document: LoomMediaScrollContainer.Document) throws -> Int {
        try XCTUnwrap(document.subviews.firstIndex(of: view))
    }

    func testLiftingUnchangedByDefault() throws {
        for modifier in [".pressScale(0.95)", ".opacity(0.5)", ".scale(0.9)"] {
            let source = #"""
            state rows = [1, 2, 3]
            ScrollView(anchor: .bottom) {
                List(spacing: 0) {
                    for r in rows key r {
                        ZStack(alignment: .bottomTrailing) {
                            Media("fill:\(r)").frame(width: 200, height: 100).id("m\(r)")
                            Rect().frame(width: 40, height: 18).background(.accent).id("badge\(r)")
                        }\#(modifier).frame(height: 110).fillWidth().id("row\(r)")
                    }
                }
            }
            """#
            let doc = try LoomCompiler.compile(source)
            let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            XCTAssertFalse(view.liftedContentFollowsRow)
            view.mediaFollowsScroll = true
            view.liftsContentOverMedia = true
            view.media = { _, _ in LiftedPlaneFillControl() }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            windows.append(window)
            view.updateNow()
            CATransaction.flush()
            let content = try XCTUnwrap((view.firstScroll()?.renderObject as? ScrollLayer)?.content)
            for r in 1...3 {
                XCTAssertTrue(isDescendant(try layer(view, "badge\(r)"), of: content), modifier)
            }
            XCTAssertTrue(view.renderer.overMedia.isEmpty, modifier)
            XCTAssertTrue(view.renderer.scrollRaised.isEmpty, modifier)
        }

        let noLift = try makeView(#"""
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack {
                        Media("fill:\(r)").frame(width: 200, height: 80)
                        Rect().frame(width: 40, height: 18).background(.accent).id("badge\(r)")
                    }.opacity(0.6).frame(height: 90).fillWidth()
                }
            }
        }
        """#, lifts: false, followsRow: true)
        XCTAssertTrue(noLift.renderer.scrollRaised.isEmpty)
        XCTAssertTrue(noLift.renderer.overMedia.isEmpty)

        let plain = try makeView(#"""
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 90).id("m\(r)")
                        Rect().frame(width: 50, height: 24).background(.accent).id("badge\(r)")
                    }.frame(width: 200, height: 90).id("row\(r)")
                }
            }
        }
        """#, followsRow: false)
        XCTAssertFalse(LoomLiftTracking.tracks(plain.renderer.followHub))
        let a = try anchor(plain, "badge1")
        XCTAssertFalse(a.followsRow)
        XCTAssertFalse(a.isAttachment)
        XCTAssertNil(a.content)
        XCTAssertNil(a.attachmentProxy)
        XCTAssertTrue(a.hostLayer === a.layer)
        XCTAssertTrue(a.layer is LoomScrollRaisedLayer)
        XCTAssertTrue(a.layer.masksToBounds)
        XCTAssertEqual(a.layer.opacity, 1)
        XCTAssertTrue(CATransform3DIsIdentity(a.layer.transform))
        XCTAssertTrue(isDescendant(try layer(plain, "badge1"), of: a.layer))
        let doc = try document(plain)
        XCTAssertFalse(doc.followsRowOrder)
        XCTAssertNil(doc.attachmentRaised)
        let raised = try XCTUnwrap(doc.raised)
        XCTAssertTrue(a.layer.superlayer === raised.content)
        XCTAssertTrue(raised.subviews.isEmpty)
        let fill = try XCTUnwrap(media["fill:1"]?.view)
        XCTAssertLessThan(try index(fill, in: doc), try index(raised, in: doc))
        XCTAssertTrue(stampedLayers(plain).isEmpty)
    }

    func testDefaultStackingWithAttachmentMediaUnchanged() throws {
        let view = try makeView(#"""
        state rows = [0, 1, 2, 3, 4, 5]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    ZStack(alignment: .topLeading) {
                        Media("row:\(row)").frame(width: 260, height: 60).id("rm\(row)")
                        Rect().frame(width: 50, height: 20).background(.accent).id("rb\(row)")
                        if row == 0 {
                            ZStack(alignment: .center) {
                                Media("pillFill").frame(width: 90, height: 24).id("pillFill")
                                Rect().frame(width: 50, height: 14).background(.accent).id("pillLabel")
                            }.frame(width: 90, height: 24)
                                .attach(id: "band", through: 4, edge: .top, floating: true)
                        }
                    }.frame(width: 260, height: 60)
                }
            }
        }.frame(width: 300, height: 240).id("scroll")
        """#, followsRow: false)
        let doc = try document(view)
        XCTAssertFalse(doc.followsRowOrder)
        XCTAssertNil(doc.attachmentRaised)
        let raised = try XCTUnwrap(doc.raised)
        let pillFill = try XCTUnwrap(media["pillFill"]?.view)
        XCTAssertLessThan(try index(pillFill, in: doc), try index(raised, in: doc), "without an overlay attachment media stays under the raised plane")
        for a in view.renderer.scrollRaised.values {
            XCTAssertFalse(a.isAttachment)
            XCTAssertFalse(a.followsRow)
            XCTAssertNil(a.content)
            XCTAssertNil(a.attachmentProxy)
            XCTAssertTrue(a.layer.masksToBounds)
            XCTAssertTrue(a.layer.superlayer === raised.content)
        }
        XCTAssertTrue(raised.subviews.isEmpty)
    }

    func testLiftTrackingIsDecidedPerView() throws {
        let source = #"""
        state rows = [1]
        state dy = 0.0
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 90).id("m\(r)")
                        Rect().frame(width: 50, height: 24).background(.accent).id("badge\(r)")
                    }.offset(y: dy).frame(width: 200, height: 90).id("row\(r)")
                }
            }
        }
        """#
        let opted = try makeView(source, followsRow: true)
        let plain = try makeView(source, followsRow: false)
        XCTAssertTrue(LoomLiftTracking.tracks(opted.renderer.followHub))
        XCTAssertFalse(LoomLiftTracking.tracks(plain.renderer.followHub))
        for view in [opted, plain] {
            view.runtime.animateNextFlush(0.5)
            view.runtime.set("dy", .double(12))
            view.updateNow()
        }
        XCTAssertFalse(stampedLayers(opted).isEmpty, "the opted-in view records its row animations")
        XCTAssertTrue(stampedLayers(plain).isEmpty, "a default view records nothing while another view opts in")
        XCTAssertFalse(liftMirrors(try anchor(opted, "badge1").layer).isEmpty)
        XCTAssertTrue(liftMirrors(try anchor(plain, "badge1").layer).isEmpty)

        opted.liftedContentFollowsRow = false
        XCTAssertFalse(LoomLiftTracking.tracks(opted.renderer.followHub))
        let unrelated = LoomLayer()
        unrelated.followHub = plain.renderer.followHub
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        unrelated.add(fade, forKey: "opacity")
        XCTAssertNil(unrelated.liftStamps)
    }

    func testRemovingARowAnimationDropsItsLiftedMirror() throws {
        let view = try makeView(#"""
        state rows = [1]
        state alpha = 0.8
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 90).id("m\(r)")
                        Rect().frame(width: 50, height: 24).background(.accent).offset(x: 20, y: 20).id("badge\(r)")
                    }.opacity(alpha).frame(height: 100).fillWidth().id("row\(r)")
                }
            }
        }
        """#)
        let a = try anchor(view, "badge1")
        view.runtime.animateNextFlush(0.5)
        view.runtime.set("alpha", .double(0.3))
        view.updateNow()
        XCTAssertFalse(liftMirrors(a.layer).isEmpty)
        var current = try XCTUnwrap(view.element(id: "badge1")).parent
        while let element = current {
            if let source = element.renderObject as? LoomLayer, let stamps = source.liftStamps {
                for key in stamps.keys { source.removeAnimation(forKey: key) }
                XCTAssertTrue(source.liftStamps?.isEmpty ?? true)
            }
            current = element.parent
        }
        XCTAssertTrue(liftMirrors(a.layer).isEmpty, "removing the row's animation removes its mirror at once")

        view.runtime.animateNextFlush(0.5)
        view.runtime.set("alpha", .double(0.9))
        view.updateNow()
        XCTAssertFalse(liftMirrors(a.layer).isEmpty)
        current = try XCTUnwrap(view.element(id: "badge1")).parent
        while let element = current {
            if let source = element.renderObject as? LoomLayer, source.liftStamps != nil { source.removeAllAnimations() }
            current = element.parent
        }
        XCTAssertTrue(liftMirrors(a.layer).isEmpty, "removing all of the row's animations removes their mirrors")
    }

    func testKeyframeTransformIsMirroredAndRotationIsNot() throws {
        let space = CALayer()
        space.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        let parent = CALayer()
        parent.frame = space.bounds
        space.addSublayer(parent)
        let source = LoomLayer()
        source.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        parent.addSublayer(source)
        let target = CALayer()
        target.anchorPoint = .zero
        target.position = source.position
        space.addSublayer(target)
        let geometry = try XCTUnwrap(LoomNativeFollow.Geometry(source: source, target: target, space: space))

        let squeeze = CAKeyframeAnimation(keyPath: "transform")
        squeeze.values = [CATransform3DMakeScale(0.5, 0.5, 1), CATransform3DMakeScale(1.2, 1.2, 1), CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        squeeze.duration = 0.3
        let mirrors = LoomRaisedFollow.mirrors(of: squeeze, key: "transform", from: source, to: target, geometry: geometry,
                                               stamp: LoomNativeFollow.stamp(), opacityFactor: 1)
        XCTAssertEqual(mirrors.count, 1)
        let mirror = try XCTUnwrap(mirrors.first?.animation as? CAKeyframeAnimation)
        XCTAssertEqual(mirror.keyPath, "transform")
        XCTAssertTrue(mirror.isAdditive)
        let values = (mirror.values ?? []).compactMap { ($0 as? NSValue)?.caTransform3DValue }
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values.first?.m11 ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(values.dropFirst().first?.m22 ?? 0, 1.2, accuracy: 0.001)
        XCTAssertTrue(values.last.map(CATransform3DIsIdentity) ?? false)

        let spin = CAKeyframeAnimation(keyPath: "transform")
        spin.values = [CATransform3DMakeRotation(0.5, 0, 0, 1), CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        XCTAssertTrue(LoomRaisedFollow.mirrors(of: spin, key: "transform", from: source, to: target, geometry: geometry,
                                               stamp: LoomNativeFollow.stamp(), opacityFactor: 1).isEmpty)
    }

    func testLiftedContentFollowsRowOpacityStaticAndAnimated() throws {
        let view = try makeView(#"""
        state rows = [1, 2]
        state alpha = 0.4
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 90).id("m\(r)")
                        Rect().frame(width: 50, height: 24).background(.accent).offset(x: 20, y: 20).id("badge\(r)")
                    }.opacity(alpha).frame(height: 100).fillWidth().id("row\(r)")
                }
            }
        }
        """#)
        let a = try anchor(view, "badge1")
        XCTAssertEqual(a.layer.opacity, 0.4, accuracy: 0.001)
        let badge = try XCTUnwrap(view.element(id: "badge1"))
        let badgeRect = view.rect(of: badge)
        func hit(_ p: CGPoint) -> NSView? { view.hitTest(view.convert(p, to: view.superview)) }
        XCTAssertTrue(hit(CGPoint(x: badgeRect.midX, y: badgeRect.midY)) === view)

        view.runtime.animateNextFlush(0.5)
        view.runtime.set("alpha", .double(0.2))
        view.updateNow()
        XCTAssertEqual(a.layer.opacity, 0.2, accuracy: 0.001)
        let keys = a.layer.animationKeys() ?? []
        let mirroredOpacity = keys.compactMap { a.layer.animation(forKey: $0) as? CABasicAnimation }
            .first { $0.keyPath == "opacity" }
        XCTAssertNotNil(mirroredOpacity)
        XCTAssertEqual((mirroredOpacity?.fromValue as? NSNumber)?.floatValue ?? -1, 0.4, accuracy: 0.01)
        XCTAssertEqual((mirroredOpacity?.toValue as? NSNumber)?.floatValue ?? -1, 0.2, accuracy: 0.01)

        view.runtime.set("alpha", .double(0))
        view.updateNow()
        XCTAssertEqual(a.layer.opacity, 0, accuracy: 0.001)
        XCTAssertFalse(hit(CGPoint(x: badgeRect.midX, y: badgeRect.midY)) === view)
    }

    func testLiftedContentFollowsAnimatedAncestorOpacityProduct() throws {
        let view = try makeView(#"""
        state rows = [1]
        state outerAlpha = 0.8
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            Media("fill:\(r)").frame(width: 200, height: 90).id("m\(r)")
                            Rect().frame(width: 50, height: 24).background(.accent).offset(x: 20, y: 20).id("badge\(r)")
                        }.opacity(0.5).frame(height: 100).fillWidth().id("inner\(r)")
                    }.opacity(outerAlpha).frame(height: 100).fillWidth().id("outer\(r)")
                }
            }
        }
        """#)
        let a = try anchor(view, "badge1")
        XCTAssertEqual(a.layer.opacity, 0.4, accuracy: 0.001)

        view.runtime.animateNextFlush(0.5)
        view.runtime.set("outerAlpha", .double(0.4))
        view.updateNow()
        XCTAssertEqual(a.layer.opacity, 0.2, accuracy: 0.001)
        let keys = a.layer.animationKeys() ?? []
        let mirroredOpacity = keys.compactMap { a.layer.animation(forKey: $0) as? CABasicAnimation }
            .first { $0.keyPath == "opacity" }
        XCTAssertNotNil(mirroredOpacity)
        XCTAssertEqual((mirroredOpacity?.fromValue as? NSNumber)?.floatValue ?? -1, 0.4, accuracy: 0.01)
        XCTAssertEqual((mirroredOpacity?.toValue as? NSNumber)?.floatValue ?? -1, 0.2, accuracy: 0.01)

        let outer = try XCTUnwrap(view.element(id: "outer1")?.renderObject as? LoomLayer)
        if let stamps = outer.liftStamps {
            for key in stamps.keys { outer.removeAnimation(forKey: key) }
        }
        XCTAssertTrue(liftMirrors(a.layer).isEmpty)
    }

    func testLiftedContentFollowsRowScaleAndTranslation() throws {
        let view = try makeView(#"""
        state rows = [1]
        state s = 0.8
        state dx = 16.0
        state dy = 8.0
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 100).id("m\(r)")
                        Rect().frame(width: 40, height: 20).background(.accent).offset(x: 20, y: 10).id("badge\(r)")
                    }.scale(s).offset(x: dx, y: dy).frame(width: 200, height: 100).id("row\(r)")
                }
            }
        }
        """#)
        let row = try XCTUnwrap(view.element(id: "row1"))
        let badge = try XCTUnwrap(view.element(id: "badge1"))
        let a = try anchor(view, "badge1")
        XCTAssertEqual(a.scaleX, 0.8, accuracy: 0.001)
        XCTAssertEqual(a.scaleY, 0.8, accuracy: 0.001)

        let rowRect = view.rect(of: row)
        let badgeRect = view.rect(of: badge)
        let expected = CGRect(
            x: rowRect.minX + 20 * 0.8,
            y: rowRect.minY + 10 * 0.8,
            width: 40 * 0.8,
            height: 20 * 0.8
        )
        XCTAssertEqual(badgeRect.minX, expected.minX, accuracy: 0.5)
        XCTAssertEqual(badgeRect.minY, expected.minY, accuracy: 0.5)
        XCTAssertEqual(badgeRect.width, expected.width, accuracy: 0.5)
        XCTAssertEqual(badgeRect.height, expected.height, accuracy: 0.5)
        XCTAssertEqual(view.hitTest(view.convert(CGPoint(x: badgeRect.midX, y: badgeRect.midY), to: view.superview)), view)

        view.runtime.animateNextFlush(0.5)
        view.runtime.set("s", .double(0.6))
        view.runtime.set("dx", .double(30))
        view.updateNow()
        let transformAnim = (a.layer.animationKeys() ?? [])
            .compactMap { a.layer.animation(forKey: $0) as? CABasicAnimation }
            .first { $0.keyPath == "transform" }
        XCTAssertNotNil(transformAnim)
        XCTAssertEqual(transformAnim?.isAdditive, true)
    }

    func testLiftedContentFollowsRowPressScale() throws {
        let view = try makeView(#"""
        state rows = [1]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .bottomTrailing) {
                        Media("fill:\(r)").frame(width: 200, height: 100).id("m\(r)")
                        Rect().frame(width: 40, height: 18).background(.accent).id("badge\(r)")
                    }.frame(width: 200, height: 100).pressScale(0.9).onTap {}.id("row\(r)")
                }
            }
        }
        """#)
        let row = try XCTUnwrap(view.element(id: "row1"))
        let a = try anchor(view, "badge1")
        view.setPressed(row, true)
        let down = (a.layer.animationKeys() ?? [])
            .filter { $0.contains(LoomView.pressScaleKey) }
            .compactMap { a.layer.animation(forKey: $0) as? CASpringAnimation }
            .first
        XCTAssertNotNil(down)
        XCTAssertEqual(down?.keyPath, "transform")
        XCTAssertEqual(down?.isAdditive, true)
        XCTAssertEqual(down?.isRemovedOnCompletion, false)
        XCTAssertEqual(down?.fillMode, .forwards)

        view.setPressed(row, false)
        let up = (a.layer.animationKeys() ?? [])
            .filter { $0.contains(LoomView.pressScaleKey) }
            .compactMap { a.layer.animation(forKey: $0) as? CASpringAnimation }
            .first
        XCTAssertNotNil(up)
        XCTAssertEqual(up?.isRemovedOnCompletion, true)
    }

    func testLiftedContentFollowsKeyedRowInsertAndRemoveFades() throws {
        let view = try makeView(#"""
        state items = ["a", "b", "c"]
        ScrollView {
            List(spacing: 0) {
                for item in items key item {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(item)").frame(width: 200, height: 60).id("m-\(item)")
                        Rect().frame(width: 50, height: 20).background(.accent).id("badge-\(item)")
                    }.frame(width: 200, height: 60).background(.card).id("row-\(item)")
                }
            }.id("rows")
        }
        """#)
        view.structuralRowFadeListIDs = ["rows"]
        let badgeB = try XCTUnwrap(view.element(id: "badge-b"))
        let oldAnchor = try anchor(view, "badge-b")
        let oldBadgeLayer = try layer(view, "badge-b")
        XCTAssertTrue(isDescendant(oldBadgeLayer, of: oldAnchor.layer))

        let authored = LoomCurve.timed(.bezier(0.38, 0.70, 0.125, 1), duration: 0.4, delay: 0)
        view.runtime.animateNextFlush(0.4, curve: authored)
        view.runtime.set("items", .list([.string("a"), .string("new"), .string("c")]))
        view.updateNow()

        let newAnchor = try anchor(view, "badge-new")
        let entrance = try XCTUnwrap(newAnchor.layer.animation(forKey: LoomKeyedRowGhost.entranceKey) as? CABasicAnimation)
        XCTAssertEqual(entrance.keyPath, "opacity")
        XCTAssertEqual((entrance.fromValue as? NSNumber)?.floatValue ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual((entrance.toValue as? NSNumber)?.floatValue ?? -1, 1, accuracy: 0.001)

        XCTAssertNil(view.renderer.scrollRaised[ObjectIdentifier(badgeB)])
        let ghost = try XCTUnwrap(view.keyedRowGhosts.first)
        XCTAssertTrue(ghost.ownsRaised(oldBadgeLayer))
        XCTAssertTrue(ghost.ownsRaised(oldAnchor.layer))
    }

    func testLiftedContentFollowsInsertedBlockSlideAndFade() throws {
        let view = try makeView(#"""
        meta structuralAnimation = 0
        state items = [0, 1, 2, 3, 4, 5]
        ScrollView(anchor: .bottom) {
            List(spacing: 0) {
                for item in items key item {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(item)").frame(width: 200, height: 50).id("m\(item)")
                        Rect().frame(width: 50, height: 20).background(.accent).id("badge\(item)")
                    }.frame(width: 200, height: 50).background(.card).id("row\(item)")
                }
            }
        }.id("scroll")
        """#)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let linear = LoomCurve.timed(.named("linear"), duration: 1, delay: 0)
        view.applyAnchored(in: scroll, anchor: .edge(.bottom),
                           transition: .animated(duration: 1, curve: linear),
                           insertedBlock: .init(keys: [.int(6), .int(7)], edge: .bottom, fades: true)) {
            view.runtime.set("items", .list((0..<8).map(Value.int)))
        }
        for key in [6, 7] {
            let a = try anchor(view, "badge\(key)")
            let keys = a.layer.animationKeys() ?? []
            XCTAssertTrue(keys.contains { $0.contains("loom.block.position") }, "badge\(key) follows block slide")
            XCTAssertTrue(keys.contains { $0.contains("loom.block.opacity") }, "badge\(key) follows block fade")
            let opacityKeys = keys.filter { (a.layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath == "opacity" }
            XCTAssertEqual(opacityKeys.count, 1, "badge\(key) keeps only the winning opacity mirror")
            XCTAssertNil(try layer(view, "badge\(key)").animation(forKey: "appear"), "badge\(key) does not double-fade with default appear")
        }
    }

    func testContentLiftsOverHostedFillInsideAttachmentAndKeepsIdleOpacity() throws {
        let view = try makeView(#"""
        state rows = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    ZStack(alignment: .topLeading) {
                        Media("row:\(row)").frame(width: 260, height: 60).id("rm\(row)")
                        Rect().frame(width: 50, height: 20).background(.accent).id("rb\(row)")
                        if row == 0 {
                            ZStack(alignment: .center) {
                                Media("pillFill").frame(width: 90, height: 24).id("pillFill")
                                Rect().frame(width: 50, height: 14).background(.accent).id("pillLabel")
                            }.frame(width: 90, height: 24)
                                .attach(id: "band", through: 9, edge: .top, floating: true, idle: ["delay": 0.3])
                        }
                    }.opacity(0.4).frame(width: 260, height: 60)
                }
            }
        }.frame(width: 300, height: 240).id("scroll")
        """#)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let clock = Clock()
        clock.install(on: view)
        view.scroll(scroll, toOffset: 180, animated: false)
        view.updateNow()
        CATransaction.flush()

        let doc = try document(view)
        let rowRaised = try XCTUnwrap(doc.raised)
        let attachRaised = try XCTUnwrap(doc.attachmentRaised)
        let rowFill = try XCTUnwrap(media["row:3"]?.view)
        let pillFill = try XCTUnwrap(media["pillFill"]?.view)
        let indices = [rowFill, rowRaised, pillFill, attachRaised].compactMap { v in doc.subviews.firstIndex { $0 === v } }
        XCTAssertEqual(indices.count, 4)
        XCTAssertEqual(indices, indices.sorted(), "stack order: row media < row raised < attachment media < attachment raised")

        let rowAnchor = try anchor(view, "rb3")
        let pillAnchor = try anchor(view, "pillLabel")
        XCTAssertTrue(pillAnchor.isAttachment)
        XCTAssertEqual(rowAnchor.layer.opacity, 0.4, accuracy: 0.001)
        XCTAssertEqual(pillAnchor.layer.opacity, 1, accuracy: 0.001, "attachment lifted content ignores host row opacity")

        let proxyView = try XCTUnwrap(pillAnchor.attachmentProxy?.view)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scroll)?.parked, true)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scroll)?.flashing, false)
        XCTAssertEqual(proxyView.alphaValue, 0, accuracy: 0.001, "parked quiet attachment starts hidden")
        XCTAssertEqual(pillFill.alphaValue, 0, accuracy: 0.001)

        view.setAttachmentTracking(true, in: scroll)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scroll)?.flashing, true)
        XCTAssertEqual(proxyView.alphaValue, 1, accuracy: 0.001)
        XCTAssertEqual(proxyView.backingLayer?.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)

        let beforeY = pillAnchor.layer.position.y
        view.scroll(scroll, toOffset: 240, animated: false)
        XCTAssertEqual(pillAnchor.layer.position.y - beforeY, 60, accuracy: 0.5, "lifted attachment follows parking scroll")

        view.setAttachmentTracking(false, in: scroll)
        clock.advance(0.31)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scroll)?.flashing, false)
        XCTAssertEqual(proxyView.alphaValue, 0, accuracy: 0.001)
        XCTAssertEqual(proxyView.backingLayer?.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.4)
    }

    func testDefaultModeIdleFadeOutMidPassFadeStartsFromPresentedOpacity() throws {
        let source = #"""
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    ZStack {
                        Rect().frame(height: 40).fillWidth()
                        if item.hasRun {
                            Rect().frame(height: 24).fill("#224466")
                                .attach(id: item.id, through: item.last, edge: .top, floating: true,
                                        idle: ["delay": 0.3, "fadeIn": 0.3, "fadeOut": 0.4])
                        }
                    }.fillWidth()
                }
            }
        }.frame(width: 280, height: 240).id("scroll")
        """#
        func rows(runs: Set<Int>) -> Value {
            .list((0..<40).map { .record(["id": .int($0), "hasRun": .bool(runs.contains($0)), "last": .int($0 + 10)]) })
        }

        let view = try makeView(source, lifts: false, followsRow: false, size: NSSize(width: 280, height: 240))
        XCTAssertFalse(view.liftedContentFollowsRow)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let scrollLayer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let clock = Clock()
        clock.install(on: view)

        view.runtime.set("items", rows(runs: [0]))
        view.updateNow()
        CATransaction.flush()

        view.setAttachmentTracking(true, in: scroll)
        view.setAttachmentTracking(false, in: scroll)

        view.window?.orderFrontRegardless()
        let start = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.content.speed = 0
        view.content.timeOffset = start
        CATransaction.commit()
        defer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.content.speed = 1
            view.content.timeOffset = 0
            CATransaction.commit()
        }
        view.window?.displayIfNeeded()
        CATransaction.flush()

        let motion = LoomViewportMotion(
            curve: .curve(.init(kind: .timing("linear"), duration: 10, delay: 0)),
            duration: 10,
            keepsPlayingThroughUpdates: true,
            continuesUnderUserScroll: true
        )
        let target = LoomRowTarget(key: .int(12), edge: .top) { _ in .distance(0) }
        let outcome = view.applyAnchored(in: scroll, target: target, motion: motion) {
            view.runtime.set("items", rows(runs: [0, 10]))
        }
        XCTAssertEqual(outcome.motion, .inWindow)
        view.window?.displayIfNeeded()
        CATransaction.flush()

        let inserted = try XCTUnwrap(scrollLayer.attachments[.int(10)])
        let passFade = try XCTUnwrap(inserted.animation(forKey: LoomAttachmentLayer.passOpacityKey) as? CABasicAnimation)
        XCTAssertEqual(passFade.fromValue as? NSNumber, 0)
        XCTAssertEqual(passFade.toValue as? NSNumber, 1)
        XCTAssertNil(inserted.animation(forKey: LoomAttachmentLayer.opacityKey))
        XCTAssertEqual(inserted.opacity, 1, accuracy: 0.001)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.content.timeOffset = passFade.beginTime + 4
        CATransaction.commit()
        view.window?.displayIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))

        let mid = try XCTUnwrap(inserted.presentation()?.opacity)
        XCTAssertEqual(mid, 0.4, accuracy: 0.05)

        clock.advance(0.31)
        XCTAssertEqual(view.attachmentState(id: .int(10), in: scroll)?.flashing, false)
        XCTAssertEqual(inserted.opacity, 0, accuracy: 0.001)
        let idleFade = try XCTUnwrap(inserted.animation(forKey: LoomAttachmentLayer.opacityKey) as? CABasicAnimation)
        XCTAssertEqual(idleFade.duration, 0.4, accuracy: 0.001)
        XCTAssertEqual(Float((idleFade.fromValue as? NSNumber)?.doubleValue ?? -1), mid, accuracy: 0.001)
        XCTAssertEqual(Float((idleFade.toValue as? NSNumber)?.doubleValue ?? -1), 0, accuracy: 0.001)
        XCTAssertEqual(idleFade.beginTime, 0, accuracy: 0.001)
        XCTAssertEqual(idleFade.fillMode, .removed)
    }

    func testPureLoomAttachmentLiftsAboveHostedRows() throws {
        let view = try makeView(#"""
        state rows = [0, 1, 2, 3, 4, 5]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    ZStack(alignment: .topLeading) {
                        Media("row:\(row)").frame(width: 260, height: 60).id("rm\(row)")
                        if row == 0 {
                            Rect().frame(width: 34, height: 34).background(.accent).id("avatar")
                                .attach(id: "av", through: 4, edge: .top, floating: true)
                        }
                    }.frame(width: 260, height: 60)
                }
            }
        }.frame(width: 300, height: 240).id("scroll")
        """#)
        let doc = try document(view)
        let attachRaised = try XCTUnwrap(doc.attachmentRaised)
        let rowFill = try XCTUnwrap(media["row:0"]?.view)
        let rowIndex = try XCTUnwrap(doc.subviews.firstIndex(of: rowFill))
        let attachIndex = try XCTUnwrap(doc.subviews.firstIndex(of: attachRaised))
        XCTAssertLessThan(rowIndex, attachIndex)
        let avatarAnchor = try anchor(view, "avatar")
        XCTAssertTrue(avatarAnchor.isAttachment)
        let avatar = try XCTUnwrap(view.element(id: "avatar"))
        let rect = view.rect(of: avatar)
        XCTAssertTrue(view.hitTest(view.convert(CGPoint(x: rect.midX, y: rect.midY), to: view.superview)) === view)
    }

    func testRotationAndMatrixStillBlockLifting() throws {
        for modifier in [".rotation(15)", ".transform([1, 0, 0, 1, 5, 0])"] {
            let view = try makeView(#"""
            state rows = [1]
            ScrollView {
                List(spacing: 0) {
                    for r in rows key r {
                        ZStack(alignment: .topLeading) {
                            Media("fill:\(r)").frame(width: 200, height: 80)
                            Rect().frame(width: 40, height: 18).background(.accent).id("badge\(r)")
                        }\#(modifier).frame(width: 200, height: 80)
                    }
                }
            }
            """#)
            XCTAssertTrue(view.renderer.scrollRaised.isEmpty, modifier)
        }
    }
}
