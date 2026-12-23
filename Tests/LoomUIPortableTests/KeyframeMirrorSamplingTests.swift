import XCTest
@testable import LoomUI
import LoomCore

final class KeyframeMirrorSamplingTests: XCTestCase {
    func testSampleEmptySingleAndClamped() {
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([], times: nil, at: 0.5), 0)
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([7], times: nil, at: 0.25), 7)
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([10, 20, 30], times: nil, at: -0.5), 10)
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([10, 20, 30], times: nil, at: 0.25), 15)
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([10, 20, 30], times: nil, at: 1.5), 30)
    }

    func testSampleWithCustomKeyTimesAndDuplicateTimes() {
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([0, 100, 200], times: [0, 0.2, 1.0], at: 0.1), 50, accuracy: 0.0001)
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([0, 100, 200], times: [0, 0.2, 1.0], at: 0.6), 150, accuracy: 0.0001)
        XCTAssertEqual(LoomKeyframeMirrorSampling.sample([1, 2, 3], times: [0.5, 0.5, 1.0], at: 0.5), 1)
    }

    func testTransformPlanFlippedAndUniform() {
        let keyframes = LoomKeyframes(values: ["x": [0, 20], "y": [10, 30], "rotation": [0, 90], "scale": [1, 2]], duration: 1, repeatCount: 1, autoreverse: false, delay: 0, timing: .named("linear"))
        let unflipped = LoomKeyframeMirrorSampling.transformPlan(for: keyframes, flippedSuperview: false)
        XCTAssertNotNil(unflipped)
        XCTAssertNil(unflipped?.track)
        XCTAssertEqual(unflipped?.samples.count, 2)
        XCTAssertEqual(unflipped?.samples[1].x ?? 0, 20, accuracy: 0.0001)
        XCTAssertEqual(unflipped?.samples[1].y ?? 0, -30, accuracy: 0.0001)
        XCTAssertEqual(unflipped?.samples[1].scaleX ?? 0, 2, accuracy: 0.0001)
        XCTAssertEqual(unflipped?.samples[1].scaleY ?? 0, 2, accuracy: 0.0001)
        XCTAssertEqual(unflipped?.samples[1].angleRadians ?? 0, -.pi / 2, accuracy: 0.0001)

        let flipped = LoomKeyframeMirrorSampling.transformPlan(for: keyframes, flippedSuperview: true)
        XCTAssertEqual(flipped?.samples[1].y ?? 0, 30, accuracy: 0.0001)
        XCTAssertEqual(flipped?.samples[1].angleRadians ?? 0, .pi / 2, accuracy: 0.0001)
    }

    func testTransformPlanNonUniformSamplingAndNilWhenAbsent() {
        let noTransform = LoomKeyframes(values: ["opacity": [0, 1]], duration: 1, repeatCount: 1, autoreverse: false, delay: 0, timing: .named("linear"))
        XCTAssertNil(LoomKeyframeMirrorSampling.transformPlan(for: noTransform, flippedSuperview: true))

        let mixed = LoomKeyframes(values: ["x": [0, 100], "scaleX": [1, 2, 3]], times: [0, 0.5, 1.0], duration: 1, repeatCount: 1, autoreverse: false, delay: 0, timing: .named("linear"))
        let plan = LoomKeyframeMirrorSampling.transformPlan(for: mixed, flippedSuperview: true)
        XCTAssertEqual(plan?.samples.count, 3)
        XCTAssertNil(plan?.times)
        XCTAssertEqual(plan?.samples[1].x ?? 0, 50, accuracy: 0.0001)
        XCTAssertEqual(plan?.samples[1].scaleX ?? 0, 2, accuracy: 0.0001)
    }

    func testClampingHelpersAndMaskSign() {
        XCTAssertEqual(LoomKeyframeMirrorSampling.clampedDuration(10, maximum: 4), 4)
        XCTAssertEqual(LoomKeyframeMirrorSampling.clampedRepeats(5, maximum: 2), 2)
        XCTAssertEqual(LoomKeyframeMirrorSampling.clampedDelay(3, maximum: 1.5), 1.5)
        XCTAssertEqual(LoomKeyframeMirrorSampling.clampedOpacities([-1, 0.5, 2], modelOpacity: 0.8), [0, 0.4, 0.8])
        XCTAssertEqual(LoomKeyframeMirrorSampling.clampedCornerRadii([-3, 0, 12]), [0, 0, 12])
        XCTAssertEqual(LoomKeyframeMirrorSampling.clampedBlurRadii([-2, 3, 20], maximumBlur: 8), [0, 3, 8])
        XCTAssertEqual(LoomKeyframeMirrorSampling.maskYSign(flippedSuperview: true, down: 1), 1)
        XCTAssertEqual(LoomKeyframeMirrorSampling.maskYSign(flippedSuperview: true, down: -1), -1)
        XCTAssertEqual(LoomKeyframeMirrorSampling.maskYSign(flippedSuperview: false, down: -1), 1)
    }
}
