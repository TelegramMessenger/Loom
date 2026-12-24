import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class CheckboxMarkTests: XCTestCase {
    private enum Motion: Equatable {
        case fade(Float, Float)
        case bounce(LoomTransform3D, LoomTransform3D)
    }

    private final class Mark: LoomCheckboxMark {
        static var motions = LoomCheckboxMotions<Motion>()
        static func fade(from: Float, to: Float) -> Motion { .fade(from, to) }
        static func bounce(from: LoomTransform3D, to: LoomTransform3D) -> Motion { .bounce(from, to) }

        var pose = LoomCheckboxPose(opacity: 0, transform: .identity)
        var shownPose: LoomCheckboxPose?
        var playing: [LoomCheckboxTrack: Motion] = [:]
        var stops = 0
        var isAnimated: Bool { !playing.isEmpty }
        func plays(_ track: LoomCheckboxTrack) -> Bool { playing[track] != nil }
        func play(_ motion: Motion, on track: LoomCheckboxTrack) { playing[track] = motion }
        func stop() {
            playing = [:]
            stops += 1
        }
    }

    private let size = CGSize(width: 12.5, height: 12.5)
    private let shown = LoomCheckboxPose(opacity: 1, transform: .identity)

    private func small(_ size: CGSize) -> LoomTransform3D {
        LoomCheckboxMotionPlan.hiddenTransform(pivot: LoomCheckboxMotionPlan.pivot(imageSize: size, scale: 1))
    }

    private func hidden(_ size: CGSize) -> LoomCheckboxPose { LoomCheckboxPose(opacity: 0, transform: small(size)) }

    func testTheFirstValueIsShownAtOnce() {
        let mark = Mark()
        var control = LoomCheckboxControl()
        control.configure(true, markSize: size, scale: 1, mark: mark)
        XCTAssertEqual(mark.pose, shown)
        XCTAssertEqual(mark.stops, 1)
        XCTAssertFalse(mark.isAnimated)
    }

    func testAnUncheckedMarkShrinksAroundThePixelOfItsPicture() {
        let mark = Mark()
        var control = LoomCheckboxControl()
        control.configure(false, markSize: size, scale: 1, mark: mark)
        XCTAssertEqual(mark.pose, hidden(size))
        XCTAssertNotEqual(mark.pose, LoomCheckboxControl().pose)
        XCTAssertEqual(mark.stops, 0)
        mark.playing[.opacity] = .fade(1, 0)
        control.configure(false, markSize: CGSize(width: 9.5, height: 9), scale: 1, mark: mark)
        XCTAssertEqual(mark.pose, hidden(size))
        XCTAssertEqual(control.pose, hidden(CGSize(width: 9.5, height: 9)))
    }

    func testAChangePlaysFromOneEndToTheOther() {
        let mark = Mark()
        var control = LoomCheckboxControl()
        control.configure(false, markSize: size, scale: 1, mark: mark)
        control.configure(true, markSize: size, scale: 1, mark: mark)
        XCTAssertEqual(mark.playing, [.opacity: .fade(0, 1), .transform: .bounce(small(size), .identity)])
        XCTAssertEqual(mark.pose, shown)
        mark.playing = [:]
        control.select(false, animated: true, mark: mark)
        XCTAssertEqual(mark.playing, [.opacity: .fade(1, 0), .transform: .bounce(.identity, small(size))])
        XCTAssertEqual(mark.pose, hidden(size))
        control.select(false, animated: false, mark: mark)
        XCTAssertEqual(mark.stops, 0)
        XCTAssertTrue(mark.isAnimated)
    }

    func testAChangeDuringTheMotionStartsFromWhatIsShown() {
        for track in LoomCheckboxTrack.allCases {
            let mark = Mark()
            var control = LoomCheckboxControl()
            control.configure(false, markSize: size, scale: 1, mark: mark)
            let half = LoomCheckboxPose(opacity: 0.4, transform: .scale(0.7, about: .zero))
            mark.playing = [track: .fade(0, 1)]
            mark.shownPose = half
            control.select(true, animated: true, mark: mark)
            XCTAssertEqual(mark.playing, [.opacity: .fade(0.4, 1), .transform: .bounce(half.transform, .identity)])
            XCTAssertEqual(mark.pose, shown)
        }
    }

    func testAMarkThatIsNotOnScreenDoesNotStartInTheMiddle() {
        let mark = Mark()
        var control = LoomCheckboxControl()
        control.configure(false, markSize: size, scale: 1, mark: mark)
        mark.playing = [.opacity: .fade(1, 0)]
        control.select(true, animated: true, mark: mark)
        XCTAssertEqual(mark.playing[.opacity], .fade(0, 1))
    }

    func testAReusedBoxIsUncheckedAndForgetsItsMotion() {
        let mark = Mark()
        var control = LoomCheckboxControl()
        control.configure(true, markSize: size, scale: 1, mark: mark)
        control.select(false, animated: true, mark: mark)
        control.select(true, animated: true, mark: mark)
        control.reset(mark: mark)
        XCTAssertFalse(mark.isAnimated)
        XCTAssertEqual(mark.pose, hidden(size))
        control.configure(true, markSize: size, scale: 1, mark: mark)
        XCTAssertFalse(mark.isAnimated)
        XCTAssertEqual(mark.pose, shown)
    }

    func testMotionsAreMadeOncePerPivotAndTheStoreStaysSmall() {
        var motions = LoomCheckboxMotions<Int>()
        var made = 0
        func fade(_ from: Float, _ to: Float) -> Int { made += 1; return made }
        func bounce(_ from: LoomTransform3D, _ to: LoomTransform3D) -> Int { made += 1; return made }
        XCTAssertEqual([motions.fade(on: true, make: fade), motions.fade(on: false, make: fade), motions.fade(on: true, make: fade)], [1, 2, 1])
        let first = motions.bounce(on: true, pivot: .zero, make: bounce)
        XCTAssertEqual(motions.bounce(on: true, pivot: .zero, make: bounce), first)
        XCTAssertNotEqual(motions.bounce(on: false, pivot: .zero, make: bounce), first)
        for x in 1 ..< LoomCheckboxMotionPlan.maxCachedPivots { _ = motions.bounce(on: true, pivot: CGPoint(x: x, y: 0), make: bounce) }
        XCTAssertEqual(motions.bounce(on: true, pivot: .zero, make: bounce), first)
        _ = motions.bounce(on: true, pivot: CGPoint(x: -1, y: 0), make: bounce)
        XCTAssertNotEqual(motions.bounce(on: true, pivot: .zero, make: bounce), first)
        XCTAssertEqual(motions.fade(on: true, make: fade), 1)
    }

    func testSizesOfTheBoxAndItsMark() {
        XCTAssertEqual(LoomCheckboxControl.imageSize(.zero), CGSize(width: 20, height: 20))
        XCTAssertEqual(LoomCheckboxControl.imageSize(CGSize(width: 14, height: 0)), CGSize(width: 14, height: 0))
        XCTAssertEqual(LoomCheckboxControl.markSize(pixels: (25, 24), scale: 2, frame: .zero), CGSize(width: 12.5, height: 12))
        XCTAssertEqual(LoomCheckboxControl.markSize(pixels: nil, scale: 2, frame: size), size)
    }
}
