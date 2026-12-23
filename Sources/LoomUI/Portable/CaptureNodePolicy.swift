import LoomCore

enum LoomCaptureNodePolicy {
    static func classify(
        isSkippedLayer: Bool,
        isShapeLayer: Bool,
        isGradientLayer: Bool
    ) -> LoomCaptureNodeKind? {
        if isSkippedLayer { return nil }
        if isShapeLayer { return .shape }
        if isGradientLayer { return .gradient }
        return .plain
    }

    static func shouldCopyRawContents(isCGImage: Bool, isIOSurface: Bool) -> Bool {
        isCGImage || isIOSurface
    }
}
