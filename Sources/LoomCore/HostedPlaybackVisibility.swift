import Foundation
import LoomGeometry

public enum LoomHostedPlaybackVisibility {
    public static func area(visible: LoomRect, playing: Bool, hysteresis: Bool) -> LoomRect {
        guard playing, hysteresis, !visible.isNull else { return visible }
        return visible.insetBy(dx: -visible.width * 0.5, dy: -max(200, visible.height * 0.5))
    }

    public static func playable(rect: LoomRect, visible: LoomRect, playing: Bool, hysteresis: Bool) -> Bool {
        !rect.isNull && rect.intersects(area(visible: visible, playing: playing, hysteresis: hysteresis))
    }

    public static func settled(rect: LoomRect, visible: LoomRect, playing: Bool, waiting: Bool, hysteresis: Bool) -> Bool {
        guard !waiting, !visible.isNull else { return false }
        if rect.isNull { return !playing }
        if playing {
            let keep = area(visible: visible, playing: true, hysteresis: hysteresis)
            return !rect.isEmpty && keep.contains(rect)
        }
        return !rect.intersects(visible)
    }

    public static func skipAllowed(previousVisible: LoomRect, visible: LoomRect, clipsStable: Bool, geometryStable: Bool, waiting: Bool) -> Bool {
        !waiting && geometryStable && clipsStable && !visible.isNull && previousVisible == visible
    }

    public static func clipped(rect: LoomRect, clips: [LoomRect], playing: Bool, hysteresis: Bool) -> LoomRect {
        var visible = rect
        for clip in clips {
            let area = Self.area(visible: clip, playing: playing, hysteresis: hysteresis)
            guard visible.intersects(area) else { return .null }
            let x = max(visible.minX, area.minX)
            let y = max(visible.minY, area.minY)
            visible = LoomRect(x: x, y: y, width: min(visible.maxX, area.maxX) - x, height: min(visible.maxY, area.maxY) - y)
        }
        return visible
    }

    public static func translationHolds(playing: Bool, marginX: CGFloat, marginY: CGFloat, gapX: CGFloat, gapY: CGFloat, dx: CGFloat, dy: CGFloat) -> Bool {
        if playing {
            return abs(dx) <= marginX && abs(dy) <= marginY
        }
        return gapX - abs(dx) > 0 || gapY - abs(dy) > 0
    }

    public static func interiorMargin(rect: LoomRect, area: LoomRect) -> (x: CGFloat, y: CGFloat)? {
        guard !rect.isNull, !rect.isEmpty, !area.isNull, area.contains(rect) else { return nil }
        return (min(rect.minX - area.minX, area.maxX - rect.maxX), min(rect.minY - area.minY, area.maxY - rect.maxY))
    }

    public static func exteriorGap(rect: LoomRect, area: LoomRect) -> (x: CGFloat, y: CGFloat)? {
        guard !rect.isNull, !area.isNull else { return (.infinity, .infinity) }
        guard !rect.intersects(area) else { return nil }
        let gapX: CGFloat
        if rect.maxX <= area.minX { gapX = area.minX - rect.maxX }
        else if rect.minX >= area.maxX { gapX = rect.minX - area.maxX }
        else { gapX = 0 }
        let gapY: CGFloat
        if rect.maxY <= area.minY { gapY = area.minY - rect.maxY }
        else if rect.minY >= area.maxY { gapY = rect.minY - area.maxY }
        else { gapY = 0 }
        return (gapX, gapY)
    }
}
