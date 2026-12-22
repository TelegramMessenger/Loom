public enum LoomLayerPass {
    public static func targetsOnlyLivePaths(opacity: Float, delay: Double, flattened: Bool, projects: Bool, reorders: Bool, masked: Bool) -> Bool {
        opacity >= 1 && delay == 0 && !flattened && !projects && !reorders && !masked
    }

    public static func canSplice(dirty: Bool, stale: Bool, animated: Bool, holdsMotion: Bool, hostedGlass: Bool, hidden: Bool, redrawn: Bool, opacity: Float, emittedOpacity: Float, cached: Bool) -> Bool {
        cached && !dirty && !stale && !animated && !holdsMotion && !hostedGlass && !hidden && !redrawn && opacity == emittedOpacity
    }
}
