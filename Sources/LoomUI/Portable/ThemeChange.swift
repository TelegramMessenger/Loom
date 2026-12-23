struct LoomThemeChange: Equatable {
    enum Step: Equatable {
        case recolor
        case redraw
        case rebuild(keepsLayout: Bool)
    }

    let sameFonts: Bool
    let sameFontFamily: Bool
    let sameImageScale: Bool
    let sameSegments: Bool
    let sameFilter: Bool

    func step(sameIdentity: Bool, force: Bool = false, rebuilds: Bool = false) -> Step {
        if sameFonts, sameImageScale, sameSegments, sameFilter {
            if !force { return .recolor }
            if !rebuilds, !sameIdentity { return .redraw }
        }
        return .rebuild(keepsLayout: sameFontFamily && sameSegments)
    }
}
