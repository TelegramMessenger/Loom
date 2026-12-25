import Foundation
import LoomCore
import LoomGeometry
import XCTest

final class MenuControlsTests: XCTestCase {
    func testSliderParseSnapFormatAndTrackInLTRAndRTL() throws {
        XCTAssertNil(LoomMenuSlider.parse(.record(["min": .double(2), "max": .double(1)])))
        let slider = try XCTUnwrap(LoomMenuSlider.parse(.record([
            "min": .double(0.2), "max": .double(2.5), "mid": .double(1.0), "value": .double(1.0),
            "icon": .string("menu_speed"), "mutedIcon": .string("menu_muted"), "onChange": .string("rateChanged")
        ])))
        XCTAssertTrue(slider.isSpeed)
        XCTAssertEqual(slider.iconOff, "menu_muted")
        XCTAssertEqual(slider.onChange, "rateChanged")
        XCTAssertEqual(slider.snapped(1.04), 1.0)
        XCTAssertEqual(slider.snapped(0.25), 0.2)
        XCTAssertEqual(slider.snapped(2.45), 2.5)
        XCTAssertEqual(slider.spoken(1.5), "1.5x")
        XCTAssertEqual(LoomMenuSlider.formatTenths(1e300, suffix: "x"), "100000000.0x")
        XCTAssertEqual(LoomMenuSlider.formatTenths(-0.5, suffix: "x"), "-0.5x")
        XCTAssertTrue(LoomMenuSlider.presetMatches(1.0, live: 1.04))
        XCTAssertFalse(LoomMenuSlider.presetMatches(1.0, live: 1.1))
        let row = CGRect(x: 20, y: 10, width: 220, height: 28)
        let ltr = slider.track(in: row, inset: 5, side: 9, rightToLeft: false)
        let rtl = slider.track(in: row, inset: 5, side: 9, rightToLeft: true)
        XCTAssertEqual(ltr.width, rtl.width)
        XCTAssertEqual(slider.value(at: ltr.maxX, in: ltr, rightToLeft: false), 2.5)
        XCTAssertEqual(slider.value(at: rtl.minX, in: rtl, rightToLeft: true), 2.5)
        XCTAssertEqual(slider.stepped(from: 1.0, increment: true), 1.115, accuracy: 1e-6)
        let volume = try XCTUnwrap(LoomMenuSlider.parse(.record(["value": .double(0.8)])))
        XCTAssertFalse(volume.isSpeed)
        XCTAssertEqual(volume.spoken(0.8), "80%")
    }

    func testStripTileParsingSizingAndRTLHitTesting() {
        let tiles = LoomMenuTile.parseStrip(.list([
            .record(["id": .string("like"), "label": .string("Like"), "media": .string("emoji:like"), "size": .double(26)]),
            .record(["id": .string("star"), "image": .string("img:star")]),
            .record(["id": .string("more"), "icon": .string("menu_expand"), "size": .double(20)]),
            .record(["label": .string("empty")])
        ]))
        XCTAssertEqual(tiles.count, 3)
        XCTAssertEqual(tiles.map(\.kind), [.media, .image, .icon])
        XCTAssertEqual(tiles.map(\.cell), [34, 34, 28])
        XCTAssertEqual(LoomMenuTile.stripSize(of: tiles), CGSize(width: 112, height: 36))
        let row = CGRect(x: 10, y: 20, width: 120, height: 36)
        let ltr = LoomMenuTile.rects(for: tiles, in: row, rightToLeft: false)
        let rtl = LoomMenuTile.rects(for: tiles, in: row, rightToLeft: true)
        XCTAssertLessThan(ltr[0].maxX, ltr[1].minX)
        XCTAssertGreaterThan(rtl[0].minX, rtl[1].maxX)
        XCTAssertEqual(LoomMenuTile.hit(at: CGPoint(x: rtl[2].midX, y: rtl[2].midY), in: tiles, rowFrame: row, rightToLeft: true), 2)
        XCTAssertNil(LoomMenuTile.hit(at: CGPoint(x: 0, y: 0), in: tiles, rowFrame: row, rightToLeft: false))
    }

    func testAnchorPlacementBubblePoseGlassEdgesAndSubtreeHelpers() throws {
        XCTAssertNil(LoomMenuAnchorPlacement.parse(["trailingAnchor": .string("")]))
        XCTAssertEqual(LoomMenuAnchorPlacement.parse(["trailingAnchor": .string("more"), "anchorX": .double(38), "anchorY": .double(30)]),
                       LoomMenuAnchorPlacement(trailingAnchor: "more", anchorX: 38, anchorY: 30))
        let size = CGSize(width: 160, height: 100)
        XCTAssertNil(LoomMenuBubble.pose(opened: nil, closed: nil, at: 1, still: false, restingRadius: 8, size: size))
        XCTAssertNil(LoomMenuBubble.pose(opened: 0, closed: 1, at: 1, still: true, restingRadius: 8, size: size))
        let stillOpen = try XCTUnwrap(LoomMenuBubble.pose(opened: 0, closed: nil, at: 0, still: true, restingRadius: 8, size: size))
        XCTAssertEqual(stillOpen.scale, 1)
        XCTAssertEqual(stillOpen.opacity, 1)
        XCTAssertFalse(stillOpen.isMoving)
        let opening = try XCTUnwrap(LoomMenuBubble.pose(opened: 1, closed: nil, at: 1, still: false, restingRadius: 8, size: size))
        XCTAssertEqual(opening.scale, Double(LoomMenuBubble.appearScale), accuracy: 1e-6)
        XCTAssertTrue(opening.isMoving)
        let light = LoomMenuPanelLook.glassEdges(dark: false), dark = LoomMenuPanelLook.glassEdges(dark: true)
        XCTAssertEqual([light.rim.alpha, dark.rim.alpha, light.hairline.alpha, dark.hairline.alpha], [0.5, 0.1, 0.2, 0.85])
        XCTAssertTrue(LoomMenuSubtree.shouldLoadMore(overflow: 400, scroll: 250, threshold: 200, rowCount: 40, loadedCount: nil))
        XCTAssertFalse(LoomMenuSubtree.shouldLoadMore(overflow: 400, scroll: 250, threshold: 200, rowCount: 40, loadedCount: 40))
        let entries = [LoomMenuEntry(title: "Disabled", enabled: false), LoomMenuEntry(title: "Hover", hovers: true)]
        XCTAssertEqual(LoomMenuSubtree.arm(1, current: nil, entries: entries, handlesHover: true), .schedule(1))
        XCTAssertEqual(LoomMenuSubtree.arm(0, current: 1, entries: entries, handlesHover: true), .cancel)
        XCTAssertEqual(LoomMenuNavigation.step(entries, from: nil, forward: true, wrap: true), 1)
    }
}
