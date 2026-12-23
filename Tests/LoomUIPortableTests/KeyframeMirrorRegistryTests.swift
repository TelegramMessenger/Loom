import XCTest
import LoomCore
@testable import LoomUI

final class KeyframeMirrorRegistryTests: XCTestCase {
    private final class MockTarget: LoomKeyframeTarget {
        var applied: [(frames: LoomKeyframes, options: LoomKeyframeMirrorOptions, hasCompletion: Bool)] = []
        var completions: [() -> Void] = []
        var removedCount = 0

        func applyKeyframes(_ k: LoomKeyframes, _ options: LoomKeyframeMirrorOptions, completion: (() -> Void)?) {
            applied.append((k, options, completion != nil))
            if let completion { completions.append(completion) }
        }

        func removeKeyframes() {
            removedCount += 1
        }
    }

    private func makeFrames(_ from: Double, _ to: Double) throws -> LoomKeyframes {
        try XCTUnwrap(LoomKeyframes.parse(.record([
            "opacity": .list([.double(from), .double(to)]),
            "duration": .double(0.3),
        ])))
    }

    func testMirrorAppliesDeduplicatesReappliesAndConsumesCompletionOnce() throws {
        let first = try makeFrames(0, 1)
        let second = try makeFrames(1, 0)
        var table: [String: LoomKeyframes] = ["hero": first]
        var mirrors: [LoomKeyframeMirror] = []
        let target = MockTarget()
        var completed = 0

        let didApply = LoomKeyframeMirrorRegistry.mirror(
            in: &mirrors,
            id: "hero",
            target: target,
            flipped: true,
            holdsLastFrame: true,
            completesWhenCut: false,
            completion: { completed += 1 },
            resolve: { table[$0] },
            maxDuration: 5,
            maxRepeats: 3,
            maxBlur: 12
        )
        XCTAssertTrue(didApply)
        XCTAssertEqual(target.applied.count, 1)
        XCTAssertTrue(target.applied[0].hasCompletion)
        XCTAssertEqual(target.applied[0].frames, first)
        XCTAssertEqual(target.applied[0].options.maximumDuration, 5)
        XCTAssertEqual(target.applied[0].options.maximumRepeats, 3)
        XCTAssertEqual(target.applied[0].options.maximumBlur, 12)
        XCTAssertTrue(target.applied[0].options.flipped)
        XCTAssertTrue(target.applied[0].options.holdsLastFrame)
        XCTAssertFalse(target.applied[0].options.completesWhenCut)
        target.completions.first?()
        XCTAssertEqual(completed, 1)

        LoomKeyframeMirrorRegistry.sync(in: &mirrors, resolve: { table[$0] }, maxDuration: 5, maxRepeats: 3, maxBlur: 12)
        XCTAssertEqual(target.applied.count, 1)

        table["hero"] = second
        LoomKeyframeMirrorRegistry.sync(in: &mirrors, resolve: { table[$0] }, maxDuration: 5, maxRepeats: 3, maxBlur: 12)
        XCTAssertEqual(target.applied.count, 2)
        XCTAssertEqual(target.applied[1].frames, second)
        XCTAssertFalse(target.applied[1].hasCompletion)

        table["hero"] = nil
        LoomKeyframeMirrorRegistry.sync(in: &mirrors, resolve: { table[$0] }, maxDuration: 5, maxRepeats: 3, maxBlur: 12)
        XCTAssertEqual(target.removedCount, 1)
        XCTAssertNil(mirrors.first?.applied)

        let missing = LoomKeyframeMirrorRegistry.mirror(
            in: &mirrors,
            id: "missing",
            target: target,
            flipped: false,
            holdsLastFrame: false,
            completesWhenCut: true,
            completion: nil,
            resolve: { table[$0] },
            maxDuration: 5,
            maxRepeats: 3,
            maxBlur: 12
        )
        XCTAssertFalse(missing)
        XCTAssertEqual(target.removedCount, 2)
    }

    func testStopPrunesDeadTargetsAndForgetAllDoesNotRemove() throws {
        let frames = try makeFrames(0, 1)
        var mirrors: [LoomKeyframeMirror] = []
        let kept = MockTarget()
        let stopped = MockTarget()

        _ = LoomKeyframeMirrorRegistry.mirror(in: &mirrors, id: "a", target: kept, flipped: true, holdsLastFrame: false, completesWhenCut: false, completion: nil, resolve: { _ in frames }, maxDuration: 2, maxRepeats: 1, maxBlur: 8)
        _ = LoomKeyframeMirrorRegistry.mirror(in: &mirrors, id: "b", target: stopped, flipped: true, holdsLastFrame: false, completesWhenCut: false, completion: nil, resolve: { _ in frames }, maxDuration: 2, maxRepeats: 1, maxBlur: 8)
        do {
            let ephemeral = MockTarget()
            _ = LoomKeyframeMirrorRegistry.mirror(in: &mirrors, id: "c", target: ephemeral, flipped: true, holdsLastFrame: false, completesWhenCut: false, completion: nil, resolve: { _ in frames }, maxDuration: 2, maxRepeats: 1, maxBlur: 8)
        }
        XCTAssertEqual(mirrors.count, 3)

        LoomKeyframeMirrorRegistry.stop(in: &mirrors, onto: stopped)
        XCTAssertEqual(stopped.removedCount, 1)
        XCTAssertEqual(kept.removedCount, 0)
        XCTAssertEqual(mirrors.count, 1)

        LoomKeyframeMirrorRegistry.forgetAll(in: &mirrors)
        XCTAssertTrue(mirrors.isEmpty)
        XCTAssertEqual(kept.removedCount, 0)
    }
}
