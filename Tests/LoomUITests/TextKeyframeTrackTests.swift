import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

@MainActor
final class TextKeyframeTrackTests: LoomUITestCase {
    private func make(_ source: String) throws -> (LoomView, LoomTestAnimationClock, TextLayer) {
        let doc = try Document(data: LoomCompiler.compile("ZStack(alignment: .topLeading) { \(source) }").encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 200, height: 80), rendersInitially: false)
        let window = makeWindow(frame: view.frame, style: [.titled])
        view.adoptBacking(of: window)
        window.contentView = view
        windows.append(window)
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120))
        view.updateNow()
        var layer: TextLayer?
        view.runtime.root.forEachDescendant { if $0.style.id == "t" { layer = $0.renderObject as? TextLayer } }
        return (view, clock, try XCTUnwrap(layer))
    }

    private func shown(_ layer: TextLayer) -> CGImage? {
        guard let contents = layer.textTrack?.presentation()?.contents else { return nil }
        return (contents as! CGImage)
    }

    func testTextTrackSwapsContentsOnCoreAnimationWithoutRenderPasses() throws {
        let (view, clock, layer) = try make("Text(\"A\").font(size: 20).keyframes(text: [\"A\", \"B\", \"C\", \"D\"], duration: 0.4).id(\"t\")")
        let track = try XCTUnwrap(layer.textTrack)
        let animation = try XCTUnwrap(track.animation(forKey: TextLayer.textTrackKey) as? CAKeyframeAnimation)
        XCTAssertEqual(animation.calculationMode, .discrete)
        XCTAssertEqual(animation.keyTimes?.map(\.doubleValue), [0, 0.25, 0.5, 0.75, 1])
        let frames = try XCTUnwrap(animation.values as? [CGImage])
        XCTAssertEqual(frames.count, 4)
        XCTAssertEqual(Set(frames.map { ObjectIdentifier($0) }).count, 4)
        XCTAssertNotNil(layer.glyphs?.animation(forKey: TextLayer.textTrackKey))
        let passes = view.renderPasses
        var seen: [CGImage?] = []
        for frame in 1 ... 60 {
            clock.advance()
            if [6, 18, 30, 42].contains(frame) { seen.append(shown(layer)) }
        }
        XCTAssertEqual(view.renderPasses, passes)
        XCTAssertTrue(seen[0] === frames[0])
        XCTAssertTrue(seen[1] === frames[1])
        XCTAssertTrue(seen[2] === frames[2])
        XCTAssertTrue(seen[3] === frames[3])
        XCTAssertNil(shown(layer))
        XCTAssertEqual(layer.glyphs?.presentation()?.opacity ?? 0, 1)
    }

    func testTimesStepTheFramesAndTheSameGlyphsShareRasters() throws {
        let (_, _, a) = try make("VStack { Text(\"x\").font(size: 20).keyframes(text: [\"A\", \"B\", \"A\"], times: [0, 0.5, 0.9], duration: 1).id(\"t\"); Text(\"y\").font(size: 20).keyframes(text: [\"B\", \"A\"], duration: 1) }")
        let animation = try XCTUnwrap(a.textTrack?.animation(forKey: TextLayer.textTrackKey) as? CAKeyframeAnimation)
        XCTAssertEqual(animation.keyTimes?.map(\.doubleValue), [0, 0.5, 0.9, 1])
        let frames = try XCTUnwrap(animation.values as? [CGImage])
        XCTAssertTrue(frames[0] === frames[2])
        XCTAssertFalse(frames[0] === frames[1])
    }

    func testRemovingTheTrackShowsTheTextAgain() throws {
        let view = try rendered("state on = true\non stop { on = false }\nZStack { Text(\"A\").keyframes(text: on ? [\"B\", \"C\"] : [], duration: 5).id(\"t\") }", width: 200, height: 80, encoded: true)
        var layer: TextLayer?
        view.runtime.root.forEachDescendant { if $0.style.id == "t" { layer = $0.renderObject as? TextLayer } }
        XCTAssertNotNil(layer?.textTrack)
        XCTAssertTrue(view.handle("stop"))
        view.updateNow()
        XCTAssertNil(layer?.textTrack)
        XCTAssertNil(layer?.glyphs?.animation(forKey: TextLayer.textTrackKey))
        XCTAssertTrue(layer?.hasGlyphs ?? false)
    }

    private func plain(_ source: String) throws -> LoomView {
        let view = try loomView(source, width: 300, height: 80, encoded: true)
        let window = makeWindow(frame: view.frame, style: [.titled])
        view.adoptBacking(of: window)
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func textLayer(_ view: LoomView, _ id: String = "t") -> TextLayer? {
        var layer: TextLayer?
        view.runtime.root.forEachDescendant { if $0.style.id == id { layer = $0.renderObject as? TextLayer } }
        return layer
    }

    private func frames(_ layer: TextLayer?) -> [CGImage] {
        (layer?.textTrackLayer?.animation(forKey: TextLayer.textTrackKey) as? CAKeyframeAnimation)?.values as? [CGImage] ?? []
    }

    func testATrackOnATextThatStartsWithoutSizeStartsWhenItGetsOne() throws {
        let view = try plain("state w = 0\non grow { w = 120 }\nZStack(alignment: .topLeading) { Text(\"\").frame(width: w, height: 30).keyframes(text: [\"A\", \"B\"], duration: 5, repeat: true).id(\"t\") }")
        XCTAssertNil(textLayer(view)?.textTrackLayer)
        XCTAssertTrue(view.handle("grow"))
        view.updateNow()
        XCTAssertEqual(frames(textLayer(view)).count, 2)
    }

    func testAThemeSwitchRedrawsTheFramesInTheNewColour() throws {
        let view = try plain("ZStack(alignment: .topLeading) { Text(\"A\").font(size: 20).keyframes(text: [\"A\", \"B\"], duration: 5, repeat: true).id(\"t\") }")
        let before = frames(textLayer(view))
        XCTAssertEqual(before.count, 2)
        view.theme = .dark
        view.updateNow()
        let after = frames(textLayer(view))
        XCTAssertEqual(after.count, 2)
        XCTAssertFalse(after[0] === before[0])
        XCTAssertNotEqual(textLayer(view)?.color, LoomTheme.light.color(.token("text"), default: "text"))
    }

    func testTheGlyphRainRecipeCompilesAndStepsScrambleThenPiece() throws {
        let source = """
        import text
        state name = "Kowalski"
        let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
        func glyph(i, tick) = bitAnd(bitXor(bitXor(wrapMul(i, 2654435761), wrapMul(tick, 40503)), wrapMul(3, 97)), 2147483647) % 62
        ZStack(alignment: .topLeading) {
            for c in text.clusters(name, ["size": 15, "weight": "semibold"], 260, 1) key c.index {
                Text("").font(size: 15, weight: .semibold).textAlign(.center).frame(width: max(1, c.width), height: 18).offset(x: c.x)
                    .keyframes(text: map(range(8), t => substring(alphabet, glyph(c.index, t), glyph(c.index, t) + 1)), duration: 0.36)
                    .accessibility(role: "none").id("s\\(c.index)")
                Text(name).font(size: 15, weight: .semibold).lineLimit(1).frame(width: 260, alignment: .leading)
                    .glyphRange(c.index, c.index + max(1, c.length))
                    .keyframes(opacity: [0, 0, 1], times: [0, 0.99, 1], duration: 0.36)
                    .accessibility(role: "none").id("p\\(c.index)")
            }
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let rain = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 300, height: 60), rendersInitially: false)
        let window = makeWindow(frame: rain.frame, style: [.titled])
        rain.adoptBacking(of: window)
        window.contentView = rain
        windows.append(window)
        let rainClock = try XCTUnwrap(LoomTestAnimationClock(view: rain, framesPerSecond: 120))
        rain.updateNow()
        let scramble = try XCTUnwrap(textLayer(rain, "s0"))
        let piece = try XCTUnwrap(rain.element(id: "p0")?.renderObject as? TextLayer)
        let steps = frames(scramble)
        XCTAssertEqual(steps.count, 8)
        let passes = rain.renderPasses
        for _ in 0 ..< 6 { rainClock.advance() }
        XCTAssertTrue((scramble.textTrackLayer?.presentation()?.contents as! CGImage?) === steps[1])
        XCTAssertEqual(piece.presentation()?.opacity ?? 1, 0, accuracy: 0.001)
        for _ in 0 ..< 40 { rainClock.advance() }
        let rest = scramble.textTrackLayer?.presentation()?.contents as! CGImage?
        XCTAssertFalse(steps.contains { $0 === rest })
        XCTAssertEqual(piece.presentation()?.opacity ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(rain.renderPasses, passes)
    }
    func testAnEmptyTextPlaysItsTrackOnItsOwnLayerWithoutExtraLayers() throws {
        let (view, clock, layer) = try make("Text(\"\").font(size: 20).frame(width: 40, height: 30).keyframes(text: [\"A\", \"B\", \"C\", \"D\"], duration: 0.4).id(\"t\")")
        XCTAssertNil(layer.textTrack)
        XCTAssertNil(layer.glyphs)
        XCTAssertTrue(layer.textTrackLayer === layer)
        XCTAssertTrue(layer.sublayers?.isEmpty ?? true)
        let animation = try XCTUnwrap(layer.animation(forKey: TextLayer.textTrackKey) as? CAKeyframeAnimation)
        XCTAssertEqual(animation.calculationMode, .discrete)
        let steps = try XCTUnwrap(animation.values as? [CGImage])
        XCTAssertEqual(steps.count, 4)
        XCTAssertEqual(layer.contentsGravity, .center)
        let passes = view.renderPasses
        var seen: [CGImage?] = []
        for frame in 1 ... 60 {
            clock.advance()
            if [6, 18, 30, 42].contains(frame) { seen.append(layer.presentation()?.contents as! CGImage?) }
        }
        XCTAssertEqual(view.renderPasses, passes)
        for index in 0 ..< 4 { XCTAssertTrue(seen[index] === steps[index], "\(index)") }
        let rest = layer.presentation()?.contents as! CGImage?
        XCTAssertFalse(steps.contains { $0 === rest })
    }

    func testRetimingATrackKeepsItsFramesAndOnlyReplacesItsTiming() throws {
        let view = try plain("state d = 0.8\non retime { d = d / 2 }\nZStack(alignment: .topLeading) { Text(\"\").font(size: 20).frame(width: 40, height: 30).keyframes(text: [\"A\", \"B\", \"A\"], y: [0, 4, 8], duration: d, since: 1).id(\"t\") }")
        let layer = try XCTUnwrap(textLayer(view))
        XCTAssertTrue(view.handle("retime"))
        view.updateNow()
        let before = frames(layer)
        XCTAssertEqual(before.count, 3)
        XCTAssertTrue(view.handle("retime"))
        view.updateNow()
        let after = frames(layer)
        XCTAssertEqual(after.count, 3)
        for index in 0 ..< 3 { XCTAssertTrue(after[index] === before[index], "\(index)") }
        XCTAssertEqual(layer.textTrackLayer?.animation(forKey: TextLayer.textTrackKey)?.duration ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(layer.animation(forKey: "loom.kf.y")?.duration ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("loom.kf.") }.sorted(), ["loom.kf.text", "loom.kf.y"])
    }

    func testANewTextOrColourDrawsNewFrames() throws {
        let view = try plain("state s = [\"A\", \"B\"]\nstate d = 5\non retime { d = 4 }\non swap { s = [\"A\", \"C\"] }\nZStack(alignment: .topLeading) { Text(\"\").font(size: 20).frame(width: 40, height: 30).keyframes(text: s, duration: d).id(\"t\") }")
        XCTAssertTrue(view.handle("retime"))
        view.updateNow()
        let before = frames(textLayer(view))
        XCTAssertTrue(view.handle("swap"))
        view.updateNow()
        let after = frames(textLayer(view))
        XCTAssertTrue(after[0] === before[0])
        XCTAssertFalse(after[1] === before[1])
        view.theme = .dark
        view.updateNow()
        XCTAssertFalse(frames(textLayer(view))[0] === after[0])
    }
    func testRepeatedFramesMergeIntoOneStepThatHoldsAsLong() throws {
        let (_, clock, layer) = try make("Text(\"\").font(size: 20).frame(width: 40, height: 30).keyframes(text: [\"A\", \"A\", \"B\", \"B\", \"B\", \"A\", \"\", \"\"], duration: 0.8).id(\"t\")")
        let animation = try XCTUnwrap(layer.textTrackLayer?.animation(forKey: TextLayer.textTrackKey) as? CAKeyframeAnimation)
        let steps = try XCTUnwrap(animation.values)
        XCTAssertEqual(steps.count, 4)
        XCTAssertEqual(animation.keyTimes?.map(\.doubleValue), [0, 0.25, 0.625, 0.75, 1])
        let a = steps[0] as AnyObject, b = steps[1] as AnyObject
        var seen: [AnyObject?] = []
        for frame in 1 ... 90 {
            clock.advance()
            if [5, 20, 35, 50, 65, 80].contains(frame) { seen.append(layer.presentation()?.contents as AnyObject?) }
        }
        XCTAssertTrue(seen[0] === a)
        XCTAssertTrue(seen[1] === a)
        XCTAssertTrue(seen[2] === b)
        XCTAssertTrue(seen[3] === b)
        XCTAssertTrue(seen[4] === a)
        XCTAssertFalse(seen[5] === a || seen[5] === b)
    }
}
