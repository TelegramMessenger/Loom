#if os(iOS)
import UIKit
import XCTest
@testable import LoomUI

final class TouchScrollRecordingTests: XCTestCase {
    private struct Recording: Decodable {
        enum Phase: String, Decodable { case dragging, decelerating }

        struct Frame: Decodable {
            let t: TimeInterval
            let phase: Phase
            let translation: CGPoint
            let recognizerVelocity: CGPoint
            let groundTruthOffset: CGPoint
        }

        struct Touch: Decodable {
            enum Phase: String, Decodable { case began, moved, ended, cancelled }
            let t: TimeInterval
            let centroid: CGPoint
            let phase: Phase
            let translation: CGPoint
            let velocity: CGPoint
            let state: Int
        }

        struct Geometry: Decodable {
            let contentHeight: CGFloat
            let boundsHeight: CGFloat
            let boundsWidth: CGFloat
            let scale: CGFloat
            let decelerationRate: CGFloat
        }

        struct RubberSample: Decodable {
            let offset: Double
            let min: Double
            let max: Double
            let range: Double
            let out: Double
        }

        let frames: [Frame]
        let touches: [Touch]
        let geometry: Geometry
        let rubberBandSamples: [RubberSample]
    }

    private func recording(_ name: String) throws -> Recording {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "TouchScrollFixtures"))
        return try JSONDecoder().decode(Recording.self, from: Data(contentsOf: url))
    }

    private let fixtures: [(name: String, tolerance: CGFloat)] = [
        ("slow-drag-release", 1.5), ("medium-flick", 3), ("flick-into-bottom", 3), ("overscroll-release", 3),
    ]

    func testDirectTouchRubberBandMatchesCapturedValues() throws {
        for fixture in fixtures {
            let samples = try recording(fixture.name).rubberBandSamples
            XCTAssertFalse(samples.isEmpty, fixture.name)
            for sample in samples {
                let geometry = ScrollRubberBandModel.Geometry(minimumOffset: sample.min, maximumOffset: sample.max, clipHeight: sample.range)
                let model = ScrollRubberBandModel(geometry: geometry, hyperbolicCoefficient: ScrollRubberBandModel.touchHyperbolicCoefficient)
                XCTAssertEqual(model.touchOffset(sample.offset), sample.out, accuracy: 0.001, fixture.name)
                XCTAssertEqual(model.touchOffset(sample.out, inverse: true), sample.offset, accuracy: 0.005, fixture.name)
            }
        }
    }

    func testEventReplayMatchesRecordedSimulatorTrajectoriesAndDeviceLanding() throws {
        for fixture in fixtures {
            let values = try replay(recording(fixture.name))
            let error = try XCTUnwrap(values.map { abs($0.observed - $0.replayed) }.max())
            XCTAssertLessThanOrEqual(error, fixture.tolerance, fixture.name)
        }
        for (name, tolerance) in [("repeat-flick", CGFloat(3)), ("device-flick", CGFloat(1))] {
            let sample = try XCTUnwrap(replay(recording(name)).last)
            XCTAssertEqual(sample.replayed, sample.observed, accuracy: tolerance, name)
        }
    }

    func testScrollViewVelocityBlendMatchesRecordedTouchMoves() throws {
        for fixture in fixtures {
            var blend: LoomTouchPanVelocity?
            var moved = 0
            for touch in try recording(fixture.name).touches {
                switch touch.phase {
                case .began:
                    blend = LoomTouchPanVelocity(at: touch.centroid, time: touch.t)
                    moved = 0
                case .moved:
                    blend?.move(to: touch.centroid, at: touch.t)
                    let velocity = try XCTUnwrap(blend?.value)
                    XCTAssertEqual(velocity.x, touch.velocity.x, accuracy: 0.5, fixture.name)
                    if moved > 0 {
                        XCTAssertEqual(velocity.y, touch.velocity.y, accuracy: 0.5, fixture.name)
                    }
                    moved += 1
                case .ended, .cancelled:
                    blend = nil
                }
            }
            XCTAssertGreaterThan(moved, 5, fixture.name)
        }
    }

    func testScrollViewVelocityBlendIgnoresAPreviousIntervalBelowTheGate() throws {
        let interval = 0x1p-24
        var blend = LoomTouchPanVelocity(at: .zero, time: 0)
        blend.move(to: CGPoint(x: 500 * interval, y: 0), at: interval)
        blend.move(to: CGPoint(x: 100 + 500 * interval, y: 0), at: 0.25 + interval)
        XCTAssertEqual(try XCTUnwrap(blend.value).x, 80, accuracy: 0.5)
        blend.move(to: CGPoint(x: 200 + 500 * interval, y: 0), at: 0.5 + interval)
        XCTAssertEqual(try XCTUnwrap(blend.value).x, 400, accuracy: 0.5)
    }

    func testScriptedPanAndIssuedGlideReplayEveryMediumFlickFrame() throws {
        try replayPipeline(recording("medium-flick"), expectedScales: [1])
    }

    func testScriptedPanAndIssuedGlideReplayEveryRepeatedFlickFrame() throws {
        try replayPipeline(recording("repeat-flick"), expectedScales: [1, 1, 1, 1, 1, 1])
    }

    private func replayPipeline(_ rec: Recording, expectedScales: [CGFloat]) throws {
        let frames = rec.frames.drop(while: { $0.phase != .dragging })
        let first = try XCTUnwrap(frames.first)
        let geometry = rec.geometry
        let host = try LoomHost("""
        ScrollView {
            Rect().frame(width: \(geometry.boundsWidth), height: \(geometry.contentHeight)).fill("#2481cc")
        }.frame(width: \(geometry.boundsWidth), height: \(geometry.boundsHeight)).id("scroll")
        """, size: CGSize(width: geometry.boundsWidth, height: geometry.boundsHeight), trust: .app)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        view.touchScrollConfiguration = { $0 === scroll ? LoomTouchScrollConfiguration(decelerationRate: .init(rawValue: geometry.decelerationRate)) : nil }
        let motion = view.layerScrollMotion
        let clockOrigin = 10.0
        var now = clockOrigin + first.t
        motion.glide.now = { now }
        view.scroll(scroll, toOffset: first.groundTruthOffset.y + first.translation.y, animated: false)
        let liftSamples = rec.touches.filter { $0.phase == .ended }
        let touchDowns = rec.touches.filter { $0.phase == .began }
        XCTAssertEqual(liftSamples.count, expectedScales.count)
        XCTAssertEqual(touchDowns.count, expectedScales.count)

        let cadence = zip(frames, frames.dropFirst()).compactMap {
            $0.phase == .decelerating && $1.phase == .decelerating ? $1.t - $0.t : nil
        }.sorted()
        let firstStep = cadence.isEmpty ? 1.0 / 60 : cadence[cadence.count / 2]
        let pan = ScriptedPan()
        pan.start = view.convert(CGPoint(x: geometry.boundsWidth / 2, y: geometry.boundsHeight / 2), to: nil)
        var lastPhase: Recording.Phase?
        var previousTranslation = CGPoint.zero
        var lift = 0
        for (index, frame) in frames.enumerated() {
            switch frame.phase {
            case .dragging:
                if lastPhase != .dragging {
                    let touchDown = try XCTUnwrap(touchDowns.indices.contains(lift) ? touchDowns[lift] : nil)
                    motion.beginTouchTracking(scroll, at: clockOrigin + touchDown.t)
                    if motion.glide.owned { motion.stopGlide(touching: true, reason: "recorded touch down") }
                    pan.state = .began
                    let xSlop = frame.translation.x == 0 ? 0 : copysign(10, frame.translation.x)
                    pan.travel = CGPoint(x: frame.translation.x + xSlop, y: frame.translation.y + copysign(10, frame.translation.y == 0 ? -1 : frame.translation.y))
                } else {
                    pan.state = .changed
                    pan.travel = CGPoint(x: frame.translation.x - previousTranslation.x, y: frame.translation.y - previousTranslation.y)
                }
                now = clockOrigin + frame.t
                pan.speed = frame.recognizerVelocity
                view.panned(pan)
                previousTranslation = frame.translation
            case .decelerating:
                if lastPhase == .dragging {
                    let sample = try XCTUnwrap(liftSamples.indices.contains(lift) ? liftSamples[lift] : nil)
                    now = clockOrigin + frame.t - firstStep
                    pan.state = .ended
                    pan.travel = .zero
                    pan.speed = sample.velocity
                    view.panned(pan)
                    let flight = try XCTUnwrap(motion.glide.plan?.touchFlight, "lift \(lift)")
                    let scale = try XCTUnwrap(expectedScales.indices.contains(lift) ? expectedScales[lift] : nil)
                    XCTAssertEqual(flight.vScale, scale, "lift \(lift)")
                    XCTAssertNotNil(layer.content.animation(forKey: LoomView.glideAnimationKey), "lift \(lift)")
                    XCTAssertNil(view.momentum)
                    lift += 1
                }
                now = clockOrigin + frame.t
                _ = motion.tickGlide()
            }
            let presented = try presentedOffset(layer, at: now, model: scroll.scrollOffset.y)
            XCTAssertEqual(presented, frame.groundTruthOffset.y, accuracy: 3, "frame \(index) at \(frame.t)")
            lastPhase = frame.phase
        }
        XCTAssertEqual(lift, expectedScales.count)
    }

    private func presentedOffset(_ layer: ScrollLayer, at time: CFTimeInterval, model: CGFloat) throws -> CGFloat {
        guard let animation = layer.content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation else { return model }
        let values = try XCTUnwrap(animation.values as? [NSValue])
        let times = try XCTUnwrap(animation.keyTimes)
        let progress = (layer.content.convertTime(time, from: nil) - animation.beginTime) / animation.duration
        let index = min(times.lastIndex { $0.doubleValue <= progress } ?? 0, values.count - 1)
        return -(layer.content.position.y + values[index].cgPointValue.y)
    }

    private func replay(_ rec: Recording) throws -> [(observed: CGFloat, replayed: CGFloat)] {
        let first = try XCTUnwrap(rec.frames.firstIndex { $0.phase == .dragging })
        let frames = rec.frames[first...]
        let geometry = rec.geometry
        let maximum = geometry.contentHeight - geometry.boundsHeight
        let deltas = zip(frames, frames.dropFirst()).compactMap {
            $0.phase == .decelerating && $1.phase == .decelerating ? ($1.t - $0.t) * 1000 : nil
        }.sorted()
        let firstStep = deltas.isEmpty ? 1000.0 / 60 : deltas[deltas.count / 2]
        var offset = frames[first].groundTruthOffset.y + frames[first].translation.y
        var touchIndex = 0
        var drag: LoomTouchScrollDrag?
        var deceleration: LoomTouchDeceleration?
        var release = LoomTouchReleaseDecision()
        var firstDecel = false

        func feed(_ touch: Recording.Touch) {
            switch touch.phase {
            case .began:
                release.beginTouchTracking(at: touch.t)
                release.beginGesture()
                drag = LoomTouchScrollDrag(offset: offset, maxY: maximum, height: geometry.boundsHeight)
                deceleration = nil
            case .moved:
                guard touch.state != 0 else { return }
                release.note(recognizerVelocity: touch.velocity, translation: touch.translation)
                if let moved = drag?.move(translation: touch.translation.y, displayed: offset, maxY: maximum,
                                          height: geometry.boundsHeight, bounceTop: true, bounceBottom: true) {
                    offset = moved
                }
            case .ended, .cancelled:
                guard drag != nil else { return }
                drag = nil
                firstDecel = true
                let outcome = release.release(recognizerVelocity: touch.velocity, at: touch.t)
                let velocity: CGFloat
                let vScale: CGFloat
                switch outcome {
                case let .decelerate(value, scale):
                    velocity = value.y
                    vScale = scale
                case .stop:
                    velocity = 0
                    vScale = 1
                }
                deceleration = LoomTouchDeceleration(offset: offset, velocity: velocity, min: 0, max: maximum, rate: geometry.decelerationRate, vScale: vScale)
            }
        }

        var previous = frames[first].t
        var result: [(CGFloat, CGFloat)] = []
        for frame in frames {
            while touchIndex < rec.touches.count, rec.touches[touchIndex].t <= frame.t + 1e-9 {
                feed(rec.touches[touchIndex])
                touchIndex += 1
            }
            if frame.phase == .decelerating {
                while drag != nil, touchIndex < rec.touches.count {
                    feed(rec.touches[touchIndex])
                    touchIndex += 1
                }
                if var motion = deceleration {
                    let step = motion.step(dtMs: firstDecel ? firstStep : (frame.t - previous) * 1000)
                    offset = motion.offset
                    deceleration = step.settled ? nil : motion
                    if step.endedDeceleration { release.resetStreakAfterDeceleration() }
                }
                firstDecel = false
            }
            previous = frame.t
            result.append((frame.groundTruthOffset.y, (offset * geometry.scale).rounded() / geometry.scale))
        }
        return result
    }
}
#endif
