import XCTest
@testable import LoomCore
@testable import LoomUI

private struct GestureFixtureFile: Decodable {
    struct WheelEvent: Decodable {
        let scrollingDelta: [Double]
        let timestamp: Double
        let phase: UInt
        let velocity: [Double]
        let consumedDelta: [Double]
        let consumedVelocity: [Double]
    }

    struct WheelCase: Decodable {
        let id: String
        let predominantAxisMode: Int
        let initDelta: [Double]
        let initTimestamp: Double
        let velocityAfterInit: [Double]
        let deltaAfterInit: [Double]
        let consumedAfterInit: [Double]
        let events: [WheelEvent]
    }

    struct AxisEvent: Decodable {
        let delta: [Double]
        let timestamp: Double
        let outputDelta: [Double]
        let velocity: [Double]
    }

    struct AxisCase: Decodable {
        let id: String
        let predominantAxisMode: Int
        let events: [AxisEvent]
    }

    struct Probe: Decodable {
        let gapSeconds: Double
        let predominantAxisMode: Int
        let resetIfOutOfDateReturned: Bool
        let velocityOfZeroDeltaAtLastPlusGapAfterCheck: [Double]
    }

    struct PipelineSetup: Decodable {
        let documentFrame: [Double]
        let clippingSize: [Double]
        let startOrigin: [Double]
        let initDelta: [Double]
        let initTimestamp: Double
    }

    struct PipelineTick: Decodable {
        let eventScrollingDelta: [Double]?
        let eventTimestamp: Double?
        let eventPhase: UInt?
        let consumedDelta: [Double]
        let monitorVelocity: [Double]
        let filteredDeltaThisTick: [Double]
        let filteredVelocity: [Double]
        let canonicalOrigin: [Double]
        let sharedVelocity: [Double]
        let isStretched: Bool
    }

    struct PipelineMomentum: Decodable {
        let initialOrigin: [Double]
        let initialVelocity: [Double]
    }

    struct PipelineCase: Decodable {
        let id: String
        let setup: PipelineSetup
        let ticks: [PipelineTick]
        let momentum: PipelineMomentum
    }

    struct Wheel: Decodable {
        let cases: [WheelCase]
    }

    struct Axis: Decodable {
        let cases: [AxisCase]
        let resetIfOutOfDateProbes: [Probe]
    }

    struct Pipeline: Decodable {
        let cases: [PipelineCase]
    }

    let gestureWheel: Wheel
    let axisFilter: Axis
    let trackpadPipeline: Pipeline
}

private func asReportedByScrollEvent(_ pointDelta: Double) -> Double {
    return pointDelta + 0
}

final class ScrollGestureVelocityModelTests: XCTestCase {
    private typealias Phase = ScrollGestureVelocityModel.Phase

    private func loadFixture() throws -> GestureFixtureFile {
        try JSONDecoder().decode(GestureFixtureFile.self, from: appKitRecording("appkit-gesture"))
    }

    private func event(_ deltaY: Double, at timestamp: Double, _ phase: Phase = .changed, momentum: Phase = [], unaccelerated: Double? = nil, scrollCount: Int = 0) -> ScrollGestureVelocityModel.Event {
        ScrollGestureVelocityModel.Event(acceleratedDeltaX: 0, acceleratedDeltaY: deltaY, unacceleratedDeltaY: unaccelerated, timestamp: timestamp,
                                         phase: phase, momentumPhase: momentum, scrollCount: scrollCount)
    }

    private func monitor(at timestamp: Double = 100) -> ScrollGestureVelocityModel {
        ScrollGestureVelocityModel(initialDeltaX: 0, initialDeltaY: 0, timestamp: timestamp)
    }

    private func pipeline(from origin: Double) -> ScrollTrackpadGestureModel {
        ScrollTrackpadGestureModel(origin: origin, geometry: .init(documentHeight: 2000, clipHeight: 400), initialDeltaX: 0, initialDeltaY: 0, timestamp: 100)
    }

    func testWheelMonitorMatchesOracle() throws {
        let fixture = try loadFixture()
        XCTAssertFalse(fixture.gestureWheel.cases.isEmpty)
        var ledger = RecordingComparison()
        for wheelCase in fixture.gestureWheel.cases {
            let mode = ScrollGestureVelocityModel.PredominantAxisMode(rawValue: wheelCase.predominantAxisMode)!
            var monitor = ScrollGestureVelocityModel(
                initialDeltaX: asReportedByScrollEvent(wheelCase.initDelta[0]),
                initialDeltaY: asReportedByScrollEvent(wheelCase.initDelta[1]),
                timestamp: wheelCase.initTimestamp,
                predominantAxisMode: mode
            )
            let id = wheelCase.id
            ledger.exact("\(id) velocityAfterInit", monitor.velocityX, monitor.velocityY, wheelCase.velocityAfterInit)
            ledger.exact("\(id) deltaAfterInit", monitor.pendingDeltaX, monitor.pendingDeltaY, wheelCase.deltaAfterInit)
            let initial = monitor.consume()
            ledger.exact("\(id) consumedAfterInit", initial.deltaX, initial.deltaY, wheelCase.consumedAfterInit)
            for (index, event) in wheelCase.events.enumerated() {
                monitor.monitor(ScrollGestureVelocityModel.Event(
                    acceleratedDeltaX: event.scrollingDelta[0],
                    acceleratedDeltaY: event.scrollingDelta[1],
                    timestamp: event.timestamp,
                    phase: ScrollGestureVelocityModel.Phase(rawValue: event.phase)
                ))
                let label = "\(id) event \(index)"
                ledger.exact("\(label) velocity", monitor.velocityX, monitor.velocityY, event.velocity)
                let consumed = monitor.consume()
                ledger.exact("\(label) consumed", consumed.deltaX, consumed.deltaY, event.consumedDelta)
                ledger.exact("\(label) consumedVelocity", consumed.velocityX, consumed.velocityY, event.consumedVelocity)
            }
        }
        ledger.report()
    }

    func testPredominantAxisFilterMatchesOracle() throws {
        let fixture = try loadFixture()
        XCTAssertFalse(fixture.axisFilter.cases.isEmpty)
        var ledger = RecordingComparison()
        for axisCase in fixture.axisFilter.cases {
            let mode = ScrollGestureVelocityModel.PredominantAxisMode(rawValue: axisCase.predominantAxisMode)!
            var filter = ScrollGestureVelocityModel.PredominantAxisFilter(mode: mode)
            for (index, event) in axisCase.events.enumerated() {
                let output = filter.filter(deltaX: event.delta[0], deltaY: event.delta[1], at: event.timestamp)
                let label = "\(axisCase.id) event \(index)"
                ledger.exact("\(label) output", output.deltaX, output.deltaY, event.outputDelta)
                ledger.exact("\(label) velocity", filter.velocityX, filter.velocityY, event.velocity)
            }
        }
        ledger.report()
    }

    func testResetIfOutOfDateProbesMatchOracle() throws {
        let fixture = try loadFixture()
        let source = try XCTUnwrap(fixture.axisFilter.cases.first { $0.id == "verticalNoisyX/mode3" })
        XCTAssertFalse(fixture.axisFilter.resetIfOutOfDateProbes.isEmpty)
        var ledger = RecordingComparison()
        for probe in fixture.axisFilter.resetIfOutOfDateProbes {
            let mode = ScrollGestureVelocityModel.PredominantAxisMode(rawValue: probe.predominantAxisMode)!
            var filter = ScrollGestureVelocityModel.PredominantAxisFilter(mode: mode)
            for event in source.events {
                _ = filter.filter(deltaX: event.delta[0], deltaY: event.delta[1], at: event.timestamp)
            }
            let last = source.events[source.events.count - 1].timestamp
            let label = "gap \(probe.gapSeconds)"
            let returned = filter.resetIfOutOfDate(at: last + probe.gapSeconds)
            ledger.flag("\(label) returned", returned, probe.resetIfOutOfDateReturned)
            _ = filter.filter(deltaX: 0, deltaY: 0, at: last + probe.gapSeconds)
            ledger.exact("\(label) velocity", filter.velocityX, filter.velocityY, probe.velocityOfZeroDeltaAtLastPlusGapAfterCheck)
        }
        ledger.report()
    }

    func testTrackpadPipelineMatchesOracleTickByTick() throws {
        let fixture = try loadFixture()
        XCTAssertFalse(fixture.trackpadPipeline.cases.isEmpty)
        var ledger = RecordingComparison()
        for pipelineCase in fixture.trackpadPipeline.cases {
            let setup = pipelineCase.setup
            let geometry = ScrollRubberBandModel.Geometry(
                documentOriginY: setup.documentFrame[1],
                documentHeight: setup.documentFrame[3],
                clipHeight: setup.clippingSize[1]
            )
            var pipeline = ScrollTrackpadGestureModel(
                origin: setup.startOrigin[1],
                geometry: geometry,
                initialDeltaX: asReportedByScrollEvent(setup.initDelta[0]),
                initialDeltaY: asReportedByScrollEvent(setup.initDelta[1]),
                timestamp: setup.initTimestamp
            )
            for (index, expected) in pipelineCase.ticks.enumerated() {
                let isLiftTick = index == pipelineCase.ticks.count - 1
                if let scrollingDelta = expected.eventScrollingDelta, let timestamp = expected.eventTimestamp, let phase = expected.eventPhase {
                    pipeline.receive(ScrollGestureVelocityModel.Event(
                        acceleratedDeltaX: scrollingDelta[0],
                        acceleratedDeltaY: scrollingDelta[1],
                        timestamp: timestamp,
                        phase: ScrollGestureVelocityModel.Phase(rawValue: phase)
                    ))
                }
                let tick = pipeline.synchronize()
                let label = "\(pipelineCase.id) tick \(index)\(isLiftTick ? " lift" : "")"
                ledger.exact("\(label) consumed", tick.consumed.deltaX, tick.consumed.deltaY, expected.consumedDelta)
                ledger.exact("\(label) monitorVelocity", tick.consumed.velocityX, tick.consumed.velocityY, expected.monitorVelocity)
                ledger.exact("\(label) filteredDelta", tick.filteredDeltaY, expected.filteredDeltaThisTick[1])
                ledger.exact("\(label) filteredVelocity", tick.filteredVelocityY, expected.filteredVelocity[1])
                ledger.exact("\(label) canonicalOrigin", tick.canonicalOrigin, expected.canonicalOrigin[1])
                ledger.exact("\(label) sharedVelocity", tick.releaseVelocity, expected.sharedVelocity[1])
                ledger.flag("\(label) isStretched", tick.isStretched, expected.isStretched)
            }
            ledger.exact("\(pipelineCase.id) cates origin", pipeline.canonicalOrigin, pipelineCase.momentum.initialOrigin[1])
            ledger.exact("\(pipelineCase.id) cates seed velocity", pipeline.releaseVelocity, pipelineCase.momentum.initialVelocity[1])
        }
        ledger.report()
    }

    func testVelocityFilterRules() {
        var filter = ScrollGestureVelocityModel.VelocityFilter()
        XCTAssertEqual(filter.filteredVelocity, 0)
        let steps = [(2.0, 10.0, 0.0), (2, 10.0005, 0), (2, 10.01, 200), (4, 10.02, 200 * (1 - 0.8) + 0.8 * 400), (-1, 10.03, -100), (-1, 10.231, 0)]
        for (delta, time, expected) in steps {
            filter.addDelta(delta, at: time)
            XCTAssertEqual(filter.filteredVelocity, expected, accuracy: expected == 0 ? 0 : 1e-9, "\(time)")
        }
        XCTAssertFalse(filter.isOutOfDate(at: 10.231))
        XCTAssertTrue(filter.isOutOfDate(at: 10.4311))
    }

    func testMayBeginResetsVelocityAndAddsRawDelta() {
        var monitor = self.monitor()
        for index in 1...5 {
            monitor.monitor(event(3, at: 100 + Double(index) / 120))
        }
        XCTAssertGreaterThan(monitor.velocityY, 0)
        monitor.monitor(ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: 5,
            acceleratedDeltaY: 1,
            timestamp: 100.1,
            phase: .mayBegin
        ))
        XCTAssertEqual(monitor.velocityY, 0)
        XCTAssertEqual(monitor.velocityX, 0)
        let consumed = monitor.consume()
        XCTAssertEqual(consumed.deltaX, 5)
        XCTAssertEqual(consumed.deltaY, 16)
    }

    func testEndedEventKeepsVelocityUnlessStale() {
        func run(gap: Double) -> Double {
            var monitor = self.monitor()
            for index in 1...10 {
                monitor.monitor(event(3, at: 100 + Double(index) / 120))
            }
            monitor.monitor(event(2, at: 100 + 10.0 / 120 + gap, .ended))
            return monitor.velocityY
        }
        XCTAssertGreaterThan(run(gap: 0.1), 0)
        XCTAssertEqual(run(gap: 0.2001), 0)
    }

    func testUnacceleratedDeltaIsUsedOnlyWhileFlagged() {
        var monitor = self.monitor()
        let event = event(10, at: 100.01, unaccelerated: 4)
        monitor.monitor(event)
        XCTAssertEqual(monitor.consume().deltaY, 10)
        monitor.shouldUseUnacceleratedDelta = true
        monitor.monitor(event)
        XCTAssertEqual(monitor.consume().deltaY, 4)
    }

    func testPipelineUnacceleratedToggleFollowsStretchOfThePreviousTick() {
        var pipeline = self.pipeline(from: 0)
        var sawStretchedTick = false
        for index in 1...60 {
            pipeline.receive(event(10, at: 100 + Double(index) / 120, unaccelerated: 5))
            let expectedDelta = pipeline.isStretched ? 5.0 : 10.0
            let tick = pipeline.synchronize()
            XCTAssertEqual(tick.consumed.deltaY, expectedDelta)
            sawStretchedTick = sawStretchedTick || tick.isStretched
            XCTAssertEqual(pipeline.monitor.shouldUseUnacceleratedDelta, tick.isStretched)
        }
        XCTAssertTrue(sawStretchedTick)
    }

    func testReleaseVelocityIsZeroedOnZeroTickWithZeroMonitorVelocity() {
        var pipeline = self.pipeline(from: 800)
        for index in 1...10 {
            pipeline.receive(event(3, at: 100 + Double(index) / 120))
            pipeline.synchronize()
        }
        let seed = pipeline.releaseVelocity
        XCTAssertLessThan(seed, 0)
        pipeline.synchronize()
        XCTAssertEqual(pipeline.releaseVelocity, seed)
        pipeline.receive(event(0, at: 100 + 10.0 / 120 + 0.25, .ended))
        pipeline.synchronize()
        let lifted = pipeline.lift()
        XCTAssertEqual(lifted.velocity, 0)
        XCTAssertEqual(lifted.origin, pipeline.canonicalOrigin)
    }

    func testScrollCountMarksDeltaAcceleratedOnNonMomentumEventsOnly() {
        var monitor = self.monitor()
        XCTAssertFalse(monitor.deltaIsAccelerated)
        monitor.monitor(event(3, at: 100.01, scrollCount: 2))
        XCTAssertFalse(monitor.deltaIsAccelerated)
        monitor.monitor(event(3, at: 100.02, scrollCount: 3))
        XCTAssertTrue(monitor.deltaIsAccelerated)
        monitor.monitor(event(3, at: 100.03, [], momentum: .changed))
        XCTAssertTrue(monitor.deltaIsAccelerated)
    }

    func testSystemMomentumEndFreezeRule() {
        func monitorAfterMomentumEnd(scrollCount: Int, momentumDelta: Double) -> ScrollGestureVelocityModel {
            var monitor = self.monitor()
            for index in 1...5 {
                monitor.monitor(event(10, at: 100 + Double(index) / 120, scrollCount: scrollCount))
            }
            for index in 6...20 {
                monitor.monitor(event(momentumDelta, at: 100 + Double(index) / 120, [], momentum: .changed))
            }
            monitor.monitor(event(0, at: 100 + 21.0 / 120, [], momentum: .ended))
            return monitor
        }
        let slowNormal = monitorAfterMomentumEnd(scrollCount: 0, momentumDelta: 0.1)
        XCTAssertTrue(slowNormal.systemMomentumEndFreezesGlide(isStretched: false))
        XCTAssertFalse(slowNormal.systemMomentumEndFreezesGlide(isStretched: true))
        let slowAccelerated = monitorAfterMomentumEnd(scrollCount: 3, momentumDelta: 0.1)
        XCTAssertFalse(slowAccelerated.systemMomentumEndFreezesGlide(isStretched: false))
        let fastAccelerated = monitorAfterMomentumEnd(scrollCount: 3, momentumDelta: 5)
        XCTAssertTrue(fastAccelerated.systemMomentumEndFreezesGlide(isStretched: false))
    }

    func testVelocityFilterIntervalBoundariesMatchLiveFilter() {
        XCTAssertEqual(0.004 - 0.002, 0.002)
        XCTAssertEqual(0.005 - 0.0025, 0.0025)
        XCTAssertEqual(0.302 - 0.102, 0.2)
        func velocity(after samples: [(delta: Double, timestamp: Double)]) -> Double {
            var filter = ScrollGestureVelocityModel.VelocityFilter()
            for sample in samples {
                filter.addDelta(sample.delta, at: sample.timestamp)
            }
            return filter.filteredVelocity
        }
        XCTAssertEqual(velocity(after: [(1, 0.002), (1, 0.004)]).bitPattern, (0x1.f4p+8 as Double).bitPattern)
        XCTAssertEqual(velocity(after: [(1, 0.0025), (1, 0.005)]).bitPattern, (0x1.9p+8 as Double).bitPattern)
        XCTAssertEqual(velocity(after: [(1, 0.002), (1, 0.0039999)]).bitPattern, (0x0p+0 as Double).bitPattern)
        XCTAssertEqual(velocity(after: [(1, 0.102), (1, 0.302)]).bitPattern, (0x1.4p+2 as Double).bitPattern)
        var stale = ScrollGestureVelocityModel.VelocityFilter()
        stale.addDelta(1, at: 0.102)
        XCTAssertFalse(stale.resetIfOutOfDate(at: 0.302))
        XCTAssertTrue(stale.resetIfOutOfDate(at: 0.3020001))
    }

    func testMomentumEndedEventIsCoalescedRawWithoutFilteringLikeLiveMonitor() {
        var monitor = self.monitor(at: 0.25)
        let events: [(delta: Double, timestamp: Double, phase: ScrollGestureVelocityModel.Phase, momentumPhase: ScrollGestureVelocityModel.Phase)] = [
            (10, 0.5, .began, []),
            (10, 0.5078125, .changed, []),
            (10, 0.515625, .changed, []),
            (6, 0.5234375, [], .began),
            (4, 0.53125, [], .changed),
            (3, 0.5390625, [], .ended),
        ]
        for event in events {
            monitor.monitor(self.event(event.delta, at: event.timestamp, event.phase, momentum: event.momentumPhase))
        }
        let ended = monitor.consume()
        XCTAssertEqual(ended.deltaY.bitPattern, (0x1.58p+5 as Double).bitPattern)
        XCTAssertEqual(ended.velocityY.bitPattern, (0x1.23d70a3d70a3dp+9 as Double).bitPattern)
        monitor.monitor(event(2, at: 0.75, [], momentum: .ended))
        let stale = monitor.consume()
        XCTAssertEqual(stale.deltaY.bitPattern, (0x1p+1 as Double).bitPattern)
        XCTAssertEqual(stale.velocityY.bitPattern, (0x0p+0 as Double).bitPattern)
    }

    func testSystemMomentumEndAcceleratedThresholdIsInclusiveAt70() {
        XCTAssertEqual(0.625 - 0.5, 0.125)
        func monitor(lastDelta: Double, scrollCount: Int) -> ScrollGestureVelocityModel {
            var monitor = self.monitor(at: 0.25)
            monitor.monitor(event(1, at: 0.5, .began, scrollCount: scrollCount))
            monitor.monitor(event(lastDelta, at: 0.625, scrollCount: scrollCount))
            return monitor
        }
        let atThreshold = monitor(lastDelta: 8.75, scrollCount: 3)
        XCTAssertEqual(atThreshold.velocityY, 70)
        XCTAssertTrue(atThreshold.systemMomentumEndFreezesGlide(isStretched: false))
        let belowThreshold = monitor(lastDelta: 8.749, scrollCount: 3)
        XCTAssertLessThan(belowThreshold.velocityY, 70)
        XCTAssertFalse(belowThreshold.systemMomentumEndFreezesGlide(isStretched: false))
        let negativeAtThreshold = monitor(lastDelta: -8.75, scrollCount: 3)
        XCTAssertTrue(negativeAtThreshold.systemMomentumEndFreezesGlide(isStretched: false))
        let notAccelerated = monitor(lastDelta: 0, scrollCount: 2)
        XCTAssertEqual(notAccelerated.velocityY, 0)
        XCTAssertTrue(notAccelerated.systemMomentumEndFreezesGlide(isStretched: false))
    }

    func testTrackpadMomentumEndJudgesStretchAtTheShownOrigin() {
        var pipeline = self.pipeline(from: 1590)
        pipeline.synchronize()
        pipeline.receive(event(-30, at: 100.01))
        pipeline.synchronize()
        pipeline.receive(event(-4, at: 100.02))
        pipeline.synchronize()
        XCTAssertEqual(pipeline.canonicalOrigin, 1624)
        XCTAssertFalse(pipeline.isStretched)
        let origins = [pipeline.canonicalOrigin, 1600.5, 1600.25, 1500, -3]
        XCTAssertEqual(origins.map { pipeline.systemMomentumEndFreezesGlide(atShownOrigin: $0) }, [false, false, true, true, false])
    }
}
