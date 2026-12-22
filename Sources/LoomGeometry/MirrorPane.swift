import Foundation

public enum LoomMirrorPane {
    public static func canReuse(dirty: Bool, stale: Bool, animated: Bool, hostedGlass: Bool, redrawn: Bool, hidden: Bool,
                                opacity: Float, emittedOpacity: Float, cached: Bool, surface: Bool, delay: Double, projects: Bool) -> Bool {
        cached && !dirty && !stale && !animated && !hostedGlass && !redrawn && !hidden && !surface
            && opacity == emittedOpacity && delay == 0 && !projects
    }

    public static func surfaceChanged(previous: UInt32, current: UInt32) -> Bool {
        previous != current
    }

    public static func needsCatchUp(emittedFrame: UInt64, sequence: UInt64) -> Bool {
        emittedFrame &+ 1 != sequence
    }
}
