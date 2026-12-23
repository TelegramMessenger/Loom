import LoomCore

enum LoomLazyTextFindSupport {
    static let maxSupportedNodes = 2048

    static func supportsKind(_ kind: NodeKind, isPager: Bool, width: Double?, height: Double?) -> Bool {
        switch kind {
        case .list, .hlist:
            return true
        case .hscroll:
            return !isPager
        case .group, .bind, .conditional, .forEach, .vstack, .hstack, .zstack, .spacer, .rect, .circle, .divider, .text, .button, .svg, .slider, .radialProgress:
            return true
        case .image, .media:
            guard let width, let height else { return false }
            return width.isFinite && height.isFinite
        default:
            return false
        }
    }

    static func supportsStyle(
        secretTextEmpty: Bool,
        counterEmpty: Bool,
        rollIsNull: Bool,
        hasNonShapeEffects: Bool,
        hasKeyframes: Bool,
        aboveNatives: Bool,
        belowNatives: Bool
    ) -> Bool {
        secretTextEmpty
            && counterEmpty
            && rollIsNull
            && !hasNonShapeEffects
            && !hasKeyframes
            && !aboveNatives
            && !belowNatives
    }
}
