import Foundation
import LoomCore

enum Flattener {
    static func hasFlatKinds(_ e: Element) -> Bool {
        let known = e.flatKinds
        if known != 0 { return known == 1 }
        let flat = holdsFlatKinds(e)
        e.flatKinds = flat ? 1 : 2
        return flat
    }

    private static func holdsFlatKinds(_ e: Element) -> Bool {
        switch e.kind {
        case .forEach where e.style.onMove != nil: return false
        case .glassWave: return false
        case .toggle, .slider, .stepSlider, .segments, .media, .textField, .spinner, .scroll, .hscroll, .list, .hlist, .progress, .radialProgress, .infiniteProgress, .voiceBlob, .pieChart, .searchField, .tokenField, .fireTimer, .timePicker, .colorPicker, .codeField, .keyEntry, .chart, .chartPreview, .chartLegend: return false
        default: break
        }
        let children = e.children
        var i = 0
        while i < children.count {
            if !hasFlatKinds(children[i]) { return false }
            i += 1
        }
        return true
    }

    static func isTextBox(_ e: Element) -> Bool {
        let s = e.style
        guard !e.children.isEmpty, s.background != nil, case .record = s.corners, e.kind != .text, e.kind != .circle, e.kind != .image, e.kind != .svg, !e.kind.isTransparent else { return false }
        return s.opacity == 1 && s.borderWidth == 0 && s.borderSides == .null && s.pathData.isEmpty && onlyText(e)
    }

    static func isBareText(_ e: Element, margin: CGSize, paints: (ColorRef) -> Bool) -> Bool {
        let s = e.style
        guard e.kind == .zstack || e.kind == .hstack || e.kind == .vstack, !e.children.isEmpty, s.opacity == 1, !s.clip, s.borderWidth == 0,
              s.borderSides == .null, s.pathData.isEmpty, s.matchedGeometry.isEmpty, entersAsBareText(e), s.pressColor == nil,
              onlyText(e), holdsText(e, in: CGRect(origin: .zero, size: e.frame.size).insetBy(dx: margin.width, dy: margin.height)) else { return false }
        return !(s.background.map(paints) ?? false)
    }

    static func entersAsBareText(_ e: Element) -> Bool {
        let transition = e.style.transition
        return !transition.isEmpty && bareTransitions.contains(transition) && e.isLazyGridCell
    }

    private static let bareTransitions: Set<String> = ["pop", "scale", "fade", "opacity"]

    private static func holdsText(_ e: Element, in room: CGRect) -> Bool {
        e.children.allSatisfy { $0.kind == .text ? room.contains($0.frame) : holdsText($0, in: room) }
    }

    private static func onlyText(_ e: Element) -> Bool {
        for c in e.children {
            if c.style.opacity != 1 { return false }
            if c.kind == .text { continue }
            guard c.kind.isTransparent, onlyText(c) else { return false }
        }
        return true
    }

    static func needsOwnLayer(_ s: ElementStyle, isDrawnShape: Bool, entersAlone: Bool = false) -> Bool {
        guard s.needsLayer else { return false }
        if isDrawnShape ? s.hasNonShapeEffects : s.hasEffects { return true }
        if s.animation > 0 || s.glassGroup >= 0 || (!entersAlone && !s.transition.isEmpty && s.transition != "none") || s.shadow > 0 || s.pressScale != 1 || s.hoverColor != nil || s.ripple != nil { return true }
        return s.scale != 1 || s.scaleX != 1 || s.scaleY != 1 || s.colorCurve != nil || !s.contentTransition.isEmpty || s.rotation != 0 || s.offsetX != 0 || s.offsetY != 0 || s.zIndex != 0 || s.keyframes != nil || s.flightTargetId != nil || s.rowPin != .null
    }

    static func blendsAsGroup(_ child: Element) -> Bool {
        let s = child.style
        if !child.children.isEmpty && (s.opacity != 1 || s.clip) { return true }
        return child.kind == .image && s.opacity != 1 && (s.background != nil || s.borderWidth > 0)
    }
}
