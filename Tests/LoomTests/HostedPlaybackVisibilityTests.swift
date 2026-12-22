import XCTest
import LoomCore
import LoomGeometry

final class HostedPlaybackVisibilityTests: XCTestCase {
    let visible = LoomRect(x: 0, y: 0, width: 520, height: 1360)

    func testHysteresisExpandsTheKeepAreaOnlyForPlayingHosts() {
        let keep = LoomHostedPlaybackVisibility.area(visible: visible, playing: true, hysteresis: true)
        XCTAssertEqual(keep.minX, -260, accuracy: 0.001)
        XCTAssertEqual(keep.minY, -680, accuracy: 0.001)
        XCTAssertEqual(keep.width, 1040, accuracy: 0.001)
        XCTAssertEqual(keep.height, 2720, accuracy: 0.001)
        XCTAssertEqual(LoomHostedPlaybackVisibility.area(visible: visible, playing: false, hysteresis: true), visible)
        XCTAssertEqual(LoomHostedPlaybackVisibility.area(visible: visible, playing: true, hysteresis: false), visible)
        let short = LoomRect(x: 0, y: 0, width: 100, height: 80)
        let shortKeep = LoomHostedPlaybackVisibility.area(visible: short, playing: true, hysteresis: true)
        XCTAssertEqual(shortKeep.minY, -200, accuracy: 0.001)
        XCTAssertEqual(shortKeep.height, 480, accuracy: 0.001)
    }

    func testPlayableMatchesIntersectionIncludingTouchingEdges() {
        let inside = LoomRect(x: 10, y: 10, width: 76, height: 76)
        let touching = LoomRect(x: 0, y: 1360, width: 76, height: 76)
        let overlapping = LoomRect(x: 0, y: 1359, width: 76, height: 76)
        XCTAssertTrue(LoomHostedPlaybackVisibility.playable(rect: inside, visible: visible, playing: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: touching, visible: visible, playing: false, hysteresis: false))
        XCTAssertTrue(LoomHostedPlaybackVisibility.playable(rect: overlapping, visible: visible, playing: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: .null, visible: visible, playing: true, hysteresis: true))
        let hysteresisOnly = LoomRect(x: 10, y: 1400, width: 76, height: 76)
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: hysteresisOnly, visible: visible, playing: false, hysteresis: true))
        XCTAssertTrue(LoomHostedPlaybackVisibility.playable(rect: hysteresisOnly, visible: visible, playing: true, hysteresis: true))
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: hysteresisOnly, visible: visible, playing: true, hysteresis: false))
    }

    func testSettledSkipsInteriorPlayingAndExteriorIdleHosts() {
        let interior = LoomRect(x: 40, y: 400, width: 76, height: 76)
        let edge = LoomRect(x: 40, y: -20, width: 76, height: 76)
        let outside = LoomRect(x: 40, y: 1500, width: 76, height: 76)
        XCTAssertTrue(LoomHostedPlaybackVisibility.settled(rect: interior, visible: visible, playing: true, waiting: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.settled(rect: edge, visible: visible, playing: true, waiting: false, hysteresis: false))
        XCTAssertTrue(LoomHostedPlaybackVisibility.settled(rect: outside, visible: visible, playing: false, waiting: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.settled(rect: interior, visible: visible, playing: false, waiting: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.settled(rect: interior, visible: visible, playing: false, waiting: true, hysteresis: false))
        XCTAssertTrue(LoomHostedPlaybackVisibility.settled(rect: .null, visible: visible, playing: false, waiting: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.settled(rect: .null, visible: visible, playing: true, waiting: false, hysteresis: false))
        let hysteresisBand = LoomRect(x: 40, y: 1400, width: 76, height: 76)
        XCTAssertTrue(LoomHostedPlaybackVisibility.settled(rect: hysteresisBand, visible: visible, playing: true, waiting: false, hysteresis: true))
        XCTAssertFalse(LoomHostedPlaybackVisibility.settled(rect: hysteresisBand, visible: visible, playing: true, waiting: false, hysteresis: false))
    }

    func testTranslationHoldsUntilAHostCrossesAnEdge() {
        let interior = LoomRect(x: 40, y: 400, width: 76, height: 76)
        let margin = LoomHostedPlaybackVisibility.interiorMargin(rect: interior, area: visible)!
        XCTAssertEqual(margin.x, 40, accuracy: 0.001)
        XCTAssertEqual(margin.y, 400, accuracy: 0.001)
        XCTAssertTrue(LoomHostedPlaybackVisibility.translationHolds(playing: true, marginX: margin.x, marginY: margin.y, gapX: 0, gapY: 0, dx: 0, dy: 160))
        XCTAssertTrue(LoomHostedPlaybackVisibility.translationHolds(playing: true, marginX: margin.x, marginY: margin.y, gapX: 0, gapY: 0, dx: 0, dy: 400))
        XCTAssertFalse(LoomHostedPlaybackVisibility.translationHolds(playing: true, marginX: margin.x, marginY: margin.y, gapX: 0, gapY: 0, dx: 0, dy: 401))
        let outside = LoomRect(x: 40, y: 1500, width: 76, height: 76)
        let gap = LoomHostedPlaybackVisibility.exteriorGap(rect: outside, area: visible)!
        XCTAssertEqual(gap.y, 140, accuracy: 0.001)
        XCTAssertTrue(LoomHostedPlaybackVisibility.translationHolds(playing: false, marginX: 0, marginY: 0, gapX: gap.x, gapY: gap.y, dx: 0, dy: -139))
        XCTAssertFalse(LoomHostedPlaybackVisibility.translationHolds(playing: false, marginX: 0, marginY: 0, gapX: gap.x, gapY: gap.y, dx: 0, dy: -140))
        XCTAssertTrue(LoomHostedPlaybackVisibility.translationHolds(playing: false, marginX: 0, marginY: 0, gapX: gap.x, gapY: gap.y, dx: 0, dy: 80))
    }

    func testResizeAndViewportOriginChangesNeedAFreshVisibilityTest() {
        let cell = LoomRect(x: 8, y: 1280, width: 76, height: 76)
        XCTAssertTrue(LoomHostedPlaybackVisibility.playable(rect: cell, visible: visible, playing: true, hysteresis: false))
        let shorter = LoomRect(x: 0, y: 0, width: 520, height: 1200)
        XCTAssertFalse(LoomHostedPlaybackVisibility.settled(rect: cell, visible: shorter, playing: true, waiting: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: cell, visible: shorter, playing: true, hysteresis: false))
        let shifted = LoomRect(x: 0, y: 40, width: 520, height: 1360)
        XCTAssertTrue(LoomHostedPlaybackVisibility.playable(rect: cell, visible: shifted, playing: true, hysteresis: false))
        let far = LoomRect(x: 0, y: 2000, width: 520, height: 1360)
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: cell, visible: far, playing: true, hysteresis: false))
        XCTAssertTrue(LoomHostedPlaybackVisibility.settled(rect: cell, visible: far, playing: false, waiting: false, hysteresis: false))
    }

    func testNestedScrollOffsetsStayInRootSpace() {
        let content = LoomRect(x: 8, y: 200, width: 76, height: 76)
        let outer = content.offsetBy(dx: 0, dy: -80)
        let inner = outer.offsetBy(dx: 12, dy: -20)
        XCTAssertTrue(LoomHostedPlaybackVisibility.playable(rect: inner, visible: visible, playing: false, hysteresis: false))
        XCTAssertTrue(LoomHostedPlaybackVisibility.settled(rect: inner, visible: visible, playing: true, waiting: false, hysteresis: false))
        let clipped = inner.offsetBy(dx: 0, dy: -180)
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: clipped, visible: visible, playing: false, hysteresis: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.settled(rect: clipped, visible: visible, playing: true, waiting: false, hysteresis: false))
        XCTAssertTrue(LoomHostedPlaybackVisibility.skipAllowed(previousVisible: visible, visible: visible, clipsStable: true, geometryStable: true, waiting: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.skipAllowed(previousVisible: visible, visible: visible, clipsStable: false, geometryStable: true, waiting: false))
        XCTAssertFalse(LoomHostedPlaybackVisibility.skipAllowed(previousVisible: visible, visible: visible.offsetBy(dx: 0, dy: 40), clipsStable: true, geometryStable: true, waiting: false))
        let strip = LoomRect(x: 0, y: 80, width: 60, height: 40)
        let media = LoomRect(x: 80, y: 90, width: 20, height: 20)
        XCTAssertTrue(LoomHostedPlaybackVisibility.clipped(rect: media, clips: [strip], playing: false, hysteresis: false).isNull)
        let revealed = media.offsetBy(dx: -30, dy: 0)
        XCTAssertFalse(LoomHostedPlaybackVisibility.clipped(rect: revealed, clips: [strip], playing: false, hysteresis: false).isNull)
        let host = LoomRect(x: 0, y: 0, width: 200, height: 160)
        XCTAssertTrue(LoomHostedPlaybackVisibility.clipped(rect: media.offsetBy(dx: 0, dy: -240), clips: [host], playing: false, hysteresis: false).isNull)
    }

    func testDynamicItemRectsAndEmptyBounds() {
        var items = (0..<8).map { LoomRect(x: 8, y: CGFloat($0) * 84, width: 76, height: 76) }
        XCTAssertEqual(items.filter { LoomHostedPlaybackVisibility.playable(rect: $0, visible: visible, playing: false, hysteresis: false) }.count, 8)
        items.insert(LoomRect(x: 8, y: -90, width: 76, height: 76), at: 0)
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: items[0], visible: visible, playing: false, hysteresis: false))
        items.removeLast()
        XCTAssertEqual(items.filter { LoomHostedPlaybackVisibility.settled(rect: $0, visible: visible, playing: true, waiting: false, hysteresis: false) }.count, 7)
        let empty = LoomRect(x: 10, y: 10, width: 0, height: 76)
        XCTAssertFalse(LoomHostedPlaybackVisibility.playable(rect: empty, visible: visible, playing: false, hysteresis: false))
        XCTAssertTrue(LoomHostedPlaybackVisibility.settled(rect: empty, visible: visible, playing: false, waiting: false, hysteresis: false))
    }

    func testFlingBandOnlyRetestsRowsNearTheMovedEdges() {
        let rowHeight: CGFloat = 84
        let rows = (0..<40).map { index -> LoomRect in
            LoomRect(x: 8, y: CGFloat(index) * rowHeight, width: 76, height: 76)
        }
        let before = Set(rows.indices.filter { LoomHostedPlaybackVisibility.playable(rect: rows[$0], visible: visible, playing: true, hysteresis: false) })
        let scrolled = rows.map { $0.offsetBy(dx: 0, dy: -160) }
        var retested = 0
        var after: Set<Int> = []
        for index in rows.indices {
            let rect = scrolled[index]
            let playing = before.contains(index)
            if LoomHostedPlaybackVisibility.settled(rect: rect, visible: visible, playing: playing, waiting: false, hysteresis: false) {
                if playing { after.insert(index) }
                continue
            }
            retested += 1
            if LoomHostedPlaybackVisibility.playable(rect: rect, visible: visible, playing: playing, hysteresis: false) {
                after.insert(index)
            }
        }
        let expected = Set(scrolled.indices.filter { LoomHostedPlaybackVisibility.playable(rect: scrolled[$0], visible: visible, playing: true, hysteresis: false) })
        XCTAssertEqual(after, expected)
        XCTAssertLessThan(retested, 12)
        XCTAssertGreaterThan(before.count, 10)
    }
}
