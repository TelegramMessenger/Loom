#if LOOM_PORTABLE
import Foundation
import LoomCompiler
@testable import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableLayerHostParityTests: XCTestCase {
    private final class ScaleRecorder: LoomHostedArtwork {
        var scales: [CGFloat] = []
        override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) { scales.append(scale) }
    }

    private final class ScaledImageSource: LoomImageSource {
        func handles(_ name: String) -> Bool { name == "badge" }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            update(nil, false)
            return nil
        }

        func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
            name == "badge" ? CGSize(width: 10 * scale, height: 10) : nil
        }
    }

    private final class EffectStub: LoomOverlayEffect {
        let layer = SimpleLayer()
        func play(finished: @escaping () -> Void) {}
    }

    private final class ControlProbe: LoomHostedControl {}

    func testFollowsLayerSizeAndIgnoresBoundsOverrideWhileSizingToFit() throws {
        let host = LoomLayerHost(document: try LoomCompiler.compile("""
        Rect().fill("red").id("r")
        """), size: CGSize(width: 20, height: 20), trust: .app)
        XCTAssertEqual(host.element(id: "r")?.frame.size, CGSize(width: 20, height: 20))
        XCTAssertEqual(host.renderPasses, 1)
        host.layer.bounds = CGRect(x: 0, y: 0, width: 50, height: 30)
        XCTAssertEqual(host.element(id: "r")?.frame.size, CGSize(width: 50, height: 30))
        XCTAssertEqual(host.renderPasses, 2)
        host.size = CGSize(width: 12, height: 8)
        XCTAssertEqual(host.element(id: "r")?.frame.size, CGSize(width: 12, height: 8))
        XCTAssertEqual(host.renderPasses, 3)

        let fitted = LoomLayerHost(document: try LoomCompiler.compile("""
        HStack(spacing: 0) { Rect().frame(width: 16, height: 12).fill("red").id("box") }
        """), trust: .app, rendersInitially: false)
        fitted.sizesToFit = true
        fitted.updateNow()
        XCTAssertEqual(fitted.size, CGSize(width: 16, height: 12))
        XCTAssertEqual(fitted.renderPasses, 1)
        fitted.layer.bounds = CGRect(x: 0, y: 0, width: 99, height: 99)
        XCTAssertEqual(fitted.view.frame.size, CGSize(width: 16, height: 12))
        XCTAssertEqual(fitted.renderPasses, 1)
    }

    func testDeferredHostRendersOnceAtFittedSizeWithLatestTheme() throws {
        var green = LoomTheme.light
        green.colors["accent"] = LoomColor(red: 0, green: 1, blue: 0, alpha: 1)
        let host = LoomLayerHost(document: try LoomCompiler.compile("""
        import theme
        state unused = 0
        state ink = nil from theme.components(.accent)
        HStack(spacing: 0) { Rect().frame(width: 10, height: 10).fill(.accent).id("r") }
        """), trust: .app, rendersInitially: false)
        host.size = CGSize(width: 20, height: 20)
        host.sizesToFit = true
        host.fittingWidth = 100
        host.theme = green
        host.set("unused", .int(1))
        XCTAssertEqual(host.renderPasses, 0)
        host.updateNow()
        XCTAssertEqual(host.renderPasses, 1)
        XCTAssertEqual(host.size, CGSize(width: 10, height: 10))
        XCTAssertEqual(host.view.frame.size, CGSize(width: 10, height: 10))
        XCTAssertEqual(host.intrinsicSize, CGSize(width: 10, height: 10))
        let ink = host.value(of: "ink")?.asList?.compactMap(\.asDouble)
        XCTAssertEqual(ink?.count, 4)
        XCTAssertEqual(ink?[0] ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(ink?[1] ?? -1, 1, accuracy: 0.01)
    }

    func testSameIdentityAndRecoloredThemeChangesApplyOnLayerHost() throws {
        var red = LoomTheme.light
        red.colors["accent"] = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)
        var sameIdentity = red
        sameIdentity.imageScale = 3
        sameIdentity.wallpaperPhase = 2
        XCTAssertEqual(red.identity, sameIdentity.identity)
        var green = LoomTheme.light
        green.colors["accent"] = LoomColor(red: 0, green: 1, blue: 0, alpha: 1)
        let host = LoomLayerHost(document: try LoomCompiler.compile("""
        import theme
        state ink = nil from theme.components(.accent)
        Rect().frame(width: 10, height: 10).fill(.accent).id("r")
        """), theme: red, size: CGSize(width: 10, height: 10), trust: .app)
        let before = host.value(of: "ink")?.asList?.compactMap(\.asDouble)
        XCTAssertEqual(before?[0] ?? -1, 1, accuracy: 0.01)
        let passes = host.renderPasses
        host.theme = sameIdentity
        XCTAssertEqual(host.theme.imageScale, 3)
        XCTAssertEqual(host.theme.wallpaperPhase, 2)
        XCTAssertGreaterThan(host.renderPasses, passes)
        host.theme = green
        XCTAssertEqual(host.theme.colorOrNil(.token("accent")), green.colorOrNil(.token("accent")))
        let after = host.value(of: "ink")?.asList?.compactMap(\.asDouble)
        XCTAssertEqual(after?[0] ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(after?[1] ?? -1, 1, accuracy: 0.01)
    }

    func testScaleUpdatesHostedLayersAndImageScaleTracking() throws {
        let recorder = ScaleRecorder()
        let document = try LoomCompiler.compile("""
        HStack(spacing: 0) {
            Media("sticker").frame(width: 16, height: 16)
            Image("badge").frame(width: 16, height: 16).id("img")
        }
        """)
        let host = LoomLayerHost(document: document, size: CGSize(width: 120, height: 20), images: ScaledImageSource(), layers: { _ in recorder }, trust: .app, scale: 1)
        XCTAssertEqual(recorder.scales.last, 1)
        XCTAssertFalse(host.hasPendingUpdate)
        host.scale = 3
        XCTAssertEqual(recorder.scales.last, 3)
        XCTAssertTrue(host.hasPendingUpdate)
        host.updateNow()
        XCTAssertFalse(host.hasPendingUpdate)

        let docLayer = LoomDocumentLayer()
        docLayer.contentsScale = 2
        docLayer.host = host
        XCTAssertEqual(host.scale, 2)
        XCTAssertEqual(recorder.scales.last, 2)
        XCTAssertTrue(host.hasPendingUpdate)
        host.updateNow()
        XCTAssertFalse(host.hasPendingUpdate)
        docLayer.contentsScale = 4
        XCTAssertEqual(host.scale, 4)
        XCTAssertEqual(recorder.scales.last, 4)
        XCTAssertTrue(host.hasPendingUpdate)
        docLayer.host = nil
        XCTAssertNil(host.layer.superlayer)
    }

    func testEnvironmentInitStructuralAnimationContentSlotAndDeinitTeardown() throws {
        var stopped = false
        let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "probe", functions: [LoomFunction("tick", kind: .source, summary: "tick")])])
        libraries.implementSource("probe.tick") { _, _, emit in
            emit(.int(1))
            return { stopped = true }
        }
        let doc = try LoomCompiler.compile("""
        import probe
        state tick = 0 from probe.tick()
        Text(l10n("greeting")).id("label")
        """, libraries: libraries)
        let parent = SimpleLayer()
        let slot = LoomLayerHostSlot(plane: .content, name: "row")
        var scrollPathNotifications = 0
        slot.onScrollPathsChange = { scrollPathNotifications += 1 }
        do {
            let host = LoomLayerHost(document: doc, theme: .light, environment: DefaultEnvironment(strings: ["greeting": "hello-layer"]),
                                     size: CGSize(width: 80, height: 20), libraries: libraries, trust: .app)
            XCTAssertEqual(host.element(id: "label")?.style.text, "hello-layer")
            XCTAssertEqual(host.value(of: "tick"), .int(1))
            XCTAssertFalse(stopped)
            host.structuralAnimation = 0.25
            XCTAssertEqual(host.view.structuralAnimation, 0.25)
            slot.host = host
            parent.addSublayer(slot.layer)
            host.updateNow()
            XCTAssertGreaterThanOrEqual(scrollPathNotifications, 1)
            slot.host = nil
            parent.addSublayer(host.layer)
            XCTAssertIdentical(host.layer.superlayer, parent)
        }
        XCTAssertTrue(stopped)
        XCTAssertTrue(parent.sublayers?.filter { $0 is LoomLayerHostRootLayer }.isEmpty ?? true)
    }

    func testLayerConcealAndOverlayFinishUseHostMotionScheduler() throws {
        let savedLater = LoomHostMotion.later
        let savedNow = LoomHostMotion.now
        var now = max(LoomHostClock.now, LoomHostMotion.latest)
        var scheduled: [(TimeInterval, () -> Void)] = []
        LoomHostMotion.now = { now }
        LoomHostMotion.later = { delay, work in scheduled.append((delay, work)) }
        defer {
            LoomHostMotion.later = savedLater
            LoomHostMotion.now = savedNow
        }

        LoomLayerConceal.hide([], key: "empty", safety: 1)
        XCTAssertTrue(scheduled.isEmpty)

        let layer = SimpleLayer()
        LoomLayerConceal.hide([layer], key: "k", safety: 0.5)
        XCTAssertEqual(layer.shownOpacity, 0)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled[0].0, 0.5)
        now += 0.6
        scheduled.removeFirst().1()
        XCTAssertEqual(layer.shownOpacity, 1)

        let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
        let view = LoomView(document: try LoomCompiler.compile("""
        import effects
        state done = 0
        on play() { effects.play("burst", "row", ["size": 40, "duration": 0.4, "then": "finished"]) }
        on finished() { done += 1 }
        ZStack(alignment: .topLeading) { Rect().frame(width: 100, height: 20).id("row") }.frame(width: 200, height: 200)
        """), frame: CGRect(x: 0, y: 0, width: 200, height: 200), trust: .app)
        let effect = EffectStub()
        view.overlayEffects = { _, _ in effect }
        window.root.addSubview(view)
        view.updateNow()
        XCTAssertTrue(view.handle("play"))
        XCTAssertEqual(view.overlayEffectCount, 1)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled[0].0, 0.4)
        scheduled.removeFirst().1()
        XCTAssertEqual(view.overlayEffectCount, 0)
        let deadline = Date().addingTimeInterval(2)
        while view.runtime.value(of: "done") != .int(1), Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(view.runtime.value(of: "done"), .int(1))
    }

    func testSharedKeyframeMirrorAndByIdNativeRelease() throws {
        let savedNow = LoomHostMotion.now
        var now = max(LoomHostClock.now, LoomHostMotion.latest)
        LoomHostMotion.now = { now }
        defer { LoomHostMotion.now = savedNow }

        let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
        let probe = ControlProbe(LoomHostView(frame: .zero))
        let view = LoomView(document: try LoomCompiler.compile("""
        ZStack {
            Media("card").frame(width: 30, height: 30).id("card")
            Spacer().frame(width: 0, height: 0).keyframes(opacity: [0, 1], duration: 1, curve: "linear").id("pulse")
        }.frame(width: 100, height: 100)
        """), frame: CGRect(x: 0, y: 0, width: 100, height: 100), media: { _, _ in probe }, trust: .app)
        window.root.addSubview(view)
        view.updateNow()

        let target = SimpleLayer()
        XCTAssertTrue(view.mirrorKeyframes(of: "pulse", onto: target))
        XCTAssertEqual(target.shownOpacity, 0, accuracy: 0.01)
        now += 0.5
        LoomHostMotion.advance(to: now)
        XCTAssertEqual(target.shownOpacity, 0.5, accuracy: 0.02)
        view.stopMirroringKeyframes(onto: target)
        XCTAssertEqual(target.shownOpacity, 1, accuracy: 0.01)
        view.forgetKeyframeMirrors()

        let released = view.releaseNativeControl(id: "card")
        XCTAssertTrue(released === probe)
        XCTAssertNil(view.releaseNative(id: "card"))
        XCTAssertNil(view.releaseNativeControl(id: "missing"))
    }
}
#endif
