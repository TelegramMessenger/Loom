import CLoomHost
import LoomCore

struct Blend: Equatable {
    static var modes: [String] { LoomBlendMode.modeNames }

    let mode: UInt32
    let linear: Bool

    init?(_ name: String) {
        guard let resolved = LoomBlendMode.desktopMode(name) else { return nil }
        mode = UInt32(resolved.index)
        linear = resolved.linear
    }

    init?(layer filter: String?) {
        guard let resolved = LoomBlendMode.desktopLayerFilter(filter) else { return nil }
        mode = UInt32(resolved.index)
        linear = resolved.linear
    }

    static func cuts(_ name: String) -> Bool { LoomBlendMode.cuts(name) }

    func apply() { loom_blend(mode, linear) }
}
