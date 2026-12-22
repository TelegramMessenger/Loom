import Foundation
import LoomCore
import LoomGeometry

enum LoomGlassGroupLogic {
    static let glassTierLimit = 3

    static func blends(spacing: CGFloat) -> Bool { spacing > 0 }

    static func translationOnly(_ t: LoomTransform3D) -> Bool {
        t.m11 == 1 && t.m12 == 0 && t.m13 == 0 && t.m14 == 0 && t.m21 == 0 && t.m22 == 1 && t.m23 == 0 && t.m24 == 0 && t.m31 == 0 && t.m32 == 0 && t.m33 == 1 && t.m34 == 0 && t.m43 == 0 && t.m44 == 1
    }

    static func scaledFrame(_ frame: CGRect, scale: CGFloat, anchor: CGPoint) -> CGRect {
        guard scale != 1 else { return frame }
        return CGRect(x: anchor.x + (frame.minX - anchor.x) * scale,
                      y: anchor.y + (frame.minY - anchor.y) * scale,
                      width: frame.width * scale, height: frame.height * scale)
    }

    static func unpressedOffset(origin: CGPoint, bounds: CGRect, style: LoomTransform3D) -> CGPoint {
        CGPoint(x: origin.x - bounds.minX + style.m41, y: origin.y - bounds.minY + style.m42)
    }

    static func keptWidth(current: CGSize, next: CGSize) -> CGRect {
        CGRect(x: 0, y: 0, width: min(current.width, next.width), height: next.height)
    }

    static func membersFit(kept: CGRect, frames: [CGRect]) -> Bool {
        frames.allSatisfy { $0.isNull || kept.contains($0) }
    }

    static func shouldHoldWidth(current: CGSize, next: CGSize) -> Bool {
        current.height == next.height && current.width > 0 && next.width > 0
    }

    static func paintsBetweenMembers(_ kind: NodeKind) -> Bool {
        switch kind {
        case .rect, .circle, .divider, .image, .svg: return true
        default: return false
        }
    }

    static func isPlainLeaf(kind: NodeKind, childrenEmpty: Bool, backdrop: Value, glassGroup: CGFloat) -> Bool {
        !kind.isTransparent && childrenEmpty && backdrop == .null && glassGroup < 0
    }

    static func pressMemberTransform(_ transform: LoomTransform3D, frame: CGRect, anchor: CGPoint, released: Bool) -> LoomTransform3D {
        guard !released else { return transform }
        var target = transform
        target.m41 += (target.m11 - 1) * (frame.midX - anchor.x)
        target.m42 += (target.m22 - 1) * (frame.midY - anchor.y)
        return target
    }

    static func role(style: ElementStyle, kind: NodeKind, glass: Bool, interactive: Bool, drawnCornersClip: Bool, hasMotionKeyframes: Bool, hasBackgroundKeyframes: Bool, hasBlurKeyframes: Bool, hasShadowKeyframes: Bool, declaresBackground: Bool, raisedOrLowered: Bool) -> LoomBlendingGlassRole {
        let clipsGlass = glass && LoomGlassStyle.clipEnabled(style.backdrop)
        let isBlocked = style.hidden || style.clip || drawnCornersClip || clipsGlass ||
            style.mask != .null || style.maskContent || style.shader != .null ||
            style.opacity < 1 || hasMotionKeyframes ||
            style.scale != 1 || style.scaleX != 1 || style.scaleY != 1 || style.rotation != 0 ||
            style.rotation3D != .null || style.transform != .null || style.anchor != .null || style.cube != .null ||
            declaresBackground || style.background != nil || style.hoverColor != nil || style.pressColor != nil || hasBackgroundKeyframes ||
            style.gradient != .null || (!glass && style.backdrop != .null) || style.blur != 0 || hasBlurKeyframes || !style.blend.isEmpty ||
            style.borderWidth != 0 || style.borderSides != .null || style.dash != .null || style.stroke != .null ||
            style.shadow != 0 || style.shadowStyle != .null || hasShadowKeyframes ||
            style.rasterize != .null || style.particles != .null || style.replicate != .null || !style.pathData.isEmpty ||
            style.aboveNatives || style.belowNatives || raisedOrLowered ||
            style.physics != .null || style.body != .null ||
            kind.isScroll || kind == .list || kind == .hlist || style.pager || kind == .particles
        return LoomBlendingGlassRole(isBoundary: style.glassGroup >= 0, isBlocked: isBlocked,
                                    hasGlass: glass, isInteractive: interactive, paintsBetweenMembers: paintsBetweenMembers(kind))
    }
}
