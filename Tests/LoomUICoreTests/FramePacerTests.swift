import Foundation
import XCTest
@testable import LoomUICore

final class FramePacerTests: XCTestCase {
    private struct Sim {
        var pacer = LoomFramePacer()
        var now: TimeInterval = 100
        var firstMiss: TimeInterval?
        var missesAfterSwitch = 0
        var switches: [TimeInterval] = []
        var misses = 0

        var levels: [Int] = []

        var period: TimeInterval { Double(pacer.divisor) / 120 }

        @discardableResult
        mutating func frame(_ work: TimeInterval) -> Bool {
            let period = self.period
            let changed = pacer.frame(timestamp: now, period: period, end: now + work, work: work, nativePeriod: 1.0 / 120)
            var next = now + period
            if work > period {
                misses += 1
                if !switches.isEmpty { missesAfterSwitch += 1 }
                if firstMiss == nil { firstMiss = now }
                while next < now + work { next += period }
            }
            if changed {
                switches.append(now)
                levels.append(pacer.divisor)
            }
            now = next
            return changed
        }

        mutating func run(_ seconds: Double, _ work: (Double) -> TimeInterval) {
            let start = now
            while now - start < seconds { frame(work(now - start)) }
        }

        mutating func halve() {
            while !pacer.halved { frame(0.011) }
        }

        mutating func recover(within seconds: Double) {
            let start = now
            let from = pacer.divisor
            while pacer.divisor == from, from > 1, now - start < seconds { frame(0.002) }
        }
    }

    func testRampingLoadHalvesTheRateBeforeTheFirstMissedFrame() {
        var sim = Sim()
        sim.run(1.2) { t in 0.003 + 0.008 * t }
        let switched = try? XCTUnwrap(sim.switches.first)
        let budgetReached = 100 + (1.0 / 120 - 0.003) / 0.008
        XCTAssertNotNil(switched)
        XCTAssertEqual(sim.pacer.reason, .projected)
        XCTAssertLessThan(switched ?? .infinity, budgetReached - 0.15)
        XCTAssertEqual(sim.switches.count, 1)
        XCTAssertEqual(sim.misses, 0)
    }

    func testSteadyLoadNearTheBudgetHalvesBeforeMisses() {
        var sim = Sim()
        sim.run(0.5) { _ in 0.0072 }
        XCTAssertTrue(sim.pacer.halved)
        XCTAssertEqual(sim.misses, 0)
        XCTAssertLessThanOrEqual((sim.switches.first ?? .infinity) - 100, 0.2)
    }

    func testSustainedOverBudgetFramesHalveTheRateWithinHalfASecond() {
        var sim = Sim()
        sim.run(2) { _ in 0.011 }
        XCTAssertTrue(sim.pacer.halved)
        XCTAssertLessThanOrEqual((sim.switches.first ?? .infinity) - 100, 0.5)
        XCTAssertEqual(sim.switches.count, 1)
        XCTAssertEqual(sim.pacer.transitions, 1)
    }

    func testMissedVsyncsHalveTheRateEvenWhenFramesAreLight() {
        var pacer = LoomFramePacer()
        var now: TimeInterval = 100
        var halved = false
        for i in 0..<200 where !halved {
            now += (i % 4 == 0 ? 2.0 : 1.0) / 120
            halved = pacer.frame(timestamp: now, period: 1.0 / 120, end: now + 0.002, work: 0.002, nativePeriod: 1.0 / 120)
        }
        XCTAssertTrue(halved)
        XCTAssertEqual(pacer.reason, .late)
    }

    func testSingleSpikesDoNotHalve() {
        var sim = Sim()
        var index = 0
        sim.run(10) { _ in
            index += 1
            return index % 30 == 0 ? 0.02 : 0.003
        }
        XCTAssertFalse(sim.pacer.halved)
        XCTAssertTrue(sim.switches.isEmpty)
        var stall = Sim()
        stall.run(1) { _ in 0.002 }
        stall.frame(0.25)
        stall.run(2) { _ in 0.002 }
        XCTAssertTrue(stall.switches.isEmpty)
    }

    func testNoisyLightLoadKeepsTheNativeRate() {
        var sim = Sim()
        var seed: UInt64 = 7
        sim.run(20) { _ in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = Double(seed >> 40) / Double(1 << 24)
            return 0.0015 + 0.0025 * noise
        }
        XCTAssertTrue(sim.switches.isEmpty)
    }

    func testFastOscillatingLoadDoesNotFlap() {
        var sim = Sim()
        sim.run(10) { t in t.truncatingRemainder(dividingBy: 0.6) < 0.3 ? 0.011 : 0.002 }
        XCTAssertEqual(sim.switches.count, 1)
        XCTAssertTrue(sim.pacer.halved)
    }

    func testSlowOscillatingLoadBacksOffAndDwells() {
        var sim = Sim()
        sim.run(40) { t in t.truncatingRemainder(dividingBy: 3) < 2.5 ? 0.002 : 0.011 }
        let gaps = zip(sim.switches.dropFirst(), sim.switches).map { $0 - $1 }
        XCTAssertGreaterThanOrEqual(gaps.min() ?? 1, LoomFramePacer.dwell)
        XCTAssertLessThanOrEqual(sim.switches.count, 7)
        XCTAssertGreaterThan(sim.pacer.recoveryDelay, LoomFramePacer.recoverySeconds)
    }

    func testRecoveryAfterTheLoadEnds() {
        var sim = Sim()
        sim.halve()
        sim.run(1.9) { _ in 0.002 }
        XCTAssertTrue(sim.pacer.halved)
        sim.recover(within: 1)
        XCTAssertFalse(sim.pacer.halved)
        XCTAssertEqual(sim.switches.count, 2)
        XCTAssertGreaterThanOrEqual(sim.switches[1] - sim.switches[0], LoomFramePacer.recoverySeconds - 1e-6)
        XCTAssertTrue(sim.pacer.probing)
        sim.run(3) { _ in 0.002 }
        XCTAssertFalse(sim.pacer.halved)
        XCTAssertFalse(sim.pacer.probing)
    }

    func testAnOverBudgetFrameRestartsRecovery() {
        var sim = Sim()
        sim.halve()
        sim.run(1.5) { _ in 0.002 }
        sim.frame(0.009)
        sim.run(1.9) { _ in 0.002 }
        XCTAssertTrue(sim.pacer.halved)
        sim.run(1) { _ in 0.002 }
        XCTAssertFalse(sim.pacer.halved)
    }

    func testFramesOverHalfTheNativeBudgetHoldSixty() {
        var sim = Sim()
        sim.halve()
        sim.run(10) { _ in 0.005 }
        XCTAssertTrue(sim.pacer.halved)
        var index = 0
        sim.run(10) { _ in
            index += 1
            return index % 5 == 0 ? 0.005 : 0.003
        }
        XCTAssertTrue(sim.pacer.halved)
        sim.run(3) { _ in
            index += 1
            return index % 20 == 0 ? 0.005 : 0.003
        }
        XCTAssertFalse(sim.pacer.halved)
    }

    func testAProbeThatFindsNoHeadroomReturnsAtOnceAndWaitsLonger() {
        var sim = Sim()
        sim.halve()
        sim.recover(within: 3)
        XCTAssertFalse(sim.pacer.halved)
        XCTAssertTrue(sim.pacer.probing)
        let recovered = sim.now
        sim.frame(0.002)
        sim.frame(0.0075)
        XCTAssertTrue(sim.pacer.halved)
        XCTAssertEqual(sim.pacer.reason, .probe)
        XCTAssertLessThan(sim.now - recovered, 0.05)
        XCTAssertEqual(sim.pacer.recoveryDelay, LoomFramePacer.recoverySeconds * 2)
        sim.run(3.5) { _ in 0.002 }
        XCTAssertTrue(sim.pacer.halved)
        sim.run(1) { _ in 0.002 }
        XCTAssertFalse(sim.pacer.halved)
    }

    func testTheRateNeedsAWarmWindowBeforeHalving() {
        var sim = Sim()
        sim.run(0.25) { _ in 0.011 }
        let first = (sim.switches.first ?? .infinity) - 100
        XCTAssertGreaterThanOrEqual(first, LoomFramePacer.warmup)
        XCTAssertLessThan(first, 0.2)
    }

    func testRecoveryAfterIdleStillNeedsLightFrames() {
        var sim = Sim()
        sim.halve()
        sim.now += 30
        sim.pacer.resume(at: sim.now)
        sim.run(0.4) { _ in 0.002 }
        XCTAssertTrue(sim.pacer.halved)
        sim.run(0.3) { _ in 0.002 }
        XCTAssertFalse(sim.pacer.halved)
    }

    func testResumeForgetsTheGapAcrossAStop() {
        var sim = Sim()
        sim.run(0.5) { _ in 0.002 }
        for _ in 0..<20 {
            sim.now += 0.5
            sim.pacer.resume(at: sim.now)
            XCTAssertFalse(sim.frame(0.002))
        }
        XCTAssertEqual(sim.pacer.lateFrames, 0)
    }

    func testResumeAfterALongPauseForgetsOldLoad() {
        var sim = Sim()
        for _ in 0..<3 { sim.frame(0.011) }
        sim.run(0.2) { _ in 0.002 }
        sim.now += 0.5
        sim.pacer.resume(at: sim.now)
        XCTAssertEqual(sim.pacer.hotFrames, 3)
        sim.now += 5
        sim.pacer.resume(at: sim.now)
        XCTAssertEqual(sim.pacer.hotFrames, 0)
        XCTAssertEqual(sim.pacer.observedFrames, 0)
    }

    func testHeavyRampDescendsSeveralLevelsBeforeMissing() {
        var sim = Sim()
        sim.run(3) { t in 0.003 + 0.0118 * t }
        XCTAssertEqual(sim.misses, 0)
        XCTAssertEqual(sim.pacer.divisor, LoomFramePacer.lowest)
        XCTAssertEqual(sim.levels, sim.levels.sorted())
        XCTAssertGreaterThanOrEqual(sim.levels.count, 3)
    }

    func testAStepFallsStraightToTheRateThatFits() {
        var sim = Sim()
        sim.run(0.5) { _ in 0.002 }
        sim.run(1) { _ in 0.024 }
        XCTAssertEqual(sim.levels.first, 4)
        XCTAssertEqual(sim.pacer.divisor, 4)
    }

    func testLoadThatFitsFortyHoldsFortyWithoutFlapping() {
        var sim = Sim()
        sim.run(12) { _ in 0.015 }
        XCTAssertEqual(sim.pacer.divisor, 3)
        XCTAssertLessThanOrEqual(sim.levels.count, 2)
        XCTAssertEqual(sim.missesAfterSwitch, 0)
    }

    func testRecoveryClimbsOneLevelAtATime() {
        var sim = Sim()
        sim.run(3) { t in 0.003 + 0.0118 * t }
        XCTAssertEqual(sim.pacer.divisor, LoomFramePacer.lowest)
        let low = sim.switches.count
        sim.run(14) { _ in 0.002 }
        XCTAssertEqual(sim.pacer.divisor, 1)
        XCTAssertEqual(Array(sim.levels[low...]), [4, 3, 2, 1])
        let climbs = Array(sim.switches[(low - 1)...])
        for (a, b) in zip(climbs, climbs.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, LoomFramePacer.recoverySeconds - 1e-6) }
    }

    func testModeSettings() {
        XCTAssertEqual(LoomFrameRateMode(setting: "auto"), .auto)
        XCTAssertEqual(LoomFrameRateMode(setting: "60"), .fixed(60))
        XCTAssertEqual(LoomFrameRateMode(setting: "120"), .native)
        XCTAssertEqual(LoomFrameRateMode(setting: "NATIVE"), .native)
        XCTAssertEqual(LoomFrameRateMode(setting: "40")?.divisor(top: 120), 3)
        XCTAssertEqual(LoomFrameRateMode(setting: "24")?.divisor(top: 120), 5)
        XCTAssertEqual(LoomFrameRateMode(setting: "10")?.divisor(top: 120), 5)
        XCTAssertNil(LoomFrameRateMode(setting: "fast"))
        XCTAssertNil(LoomFrameRateMode(setting: nil))
    }
}
