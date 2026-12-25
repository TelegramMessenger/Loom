import LoomCore


extension Element {
    var takesSliderSteps: Bool { kind == .slider && !style.disabled && isInteractive }
}

extension LoomAccessibilityHost {
    func isAdjustable(_ e: Element) -> Bool {
        runtime.hasAdjustables && e.style.onAccessibilityAdjust != nil && !e.style.disabled
    }

    func takesAccessibilityAdjust(_ e: Element) -> Bool {
        e.takesSliderSteps || (e.kind == .stepSlider && isInteractive(e)) || isAdjustable(e)
    }

    func takesAccessibilityPress(_ e: Element) -> Bool {
        accessibilityPressAction(for: e) != nil || singleLink(e) != nil ? !e.style.disabled : isInteractive(e)
    }

    func localizedAction(_ key: String, _ fallback: String) -> String {
        let text = runtime.environment?.localized(key) ?? key
        return text == key ? fallback : text
    }

    func chartSteps(for e: Element) -> [(name: String, step: ChartAccessibility.Step)] {
        guard !e.style.disabled else { return [] }
        switch e.kind {
        case .chartPreview:
            var zoomed = false
            if case let .chartPreview(_, shown) = shownControl(e) { zoomed = shown }
            return ChartAccessibility.previewSteps(zoomed: zoomed) { runtime.environment?.localized($0) }
        case .chartLegend:
            guard case let .chartLegend(series, _) = shownControl(e) else { return [] }
            return ChartAccessibility.seriesSteps(series)
        default:
            return []
        }
    }
}
