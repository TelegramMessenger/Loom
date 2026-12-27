import CLoomBridge
import LoomBridge

public enum LoomAudioSynth {
    public static let prefix = "builtin:"
    public static let names: [String] = ["blip", "coin", "jump", "hit", "laser", "explosion", "powerup", "step", "engine", "hum", "music1", "music2"]

    public static func isBuiltin(_ name: String) -> Bool {
        name.hasPrefix(prefix) && names.contains(String(name.dropFirst(prefix.count)))
    }

    static func isLarge(_ name: String) -> Bool {
        name == "builtin:music1" || name == "builtin:music2"
    }

    public static func make(_ full: String) -> LoomAudioClip? {
        guard isBuiltin(full) else { return nil }
        let name = Array(full.dropFirst(prefix.count).utf8), answer = loom_mixer_synth(name, name.count)
        guard let kept = try? LoomBridgeObject(answer) else { return nil }
        return LoomAudioClip(name: full, kept: kept, channels: isLarge(full) ? 2 : 1, frames: answer.length)
    }
}
