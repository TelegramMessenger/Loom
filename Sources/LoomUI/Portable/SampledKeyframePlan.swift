import LoomCore

extension LoomSampledKeyframeTrack {
    static func splitChannels(_ keyframes: LoomKeyframes, mirrored: Bool) -> (channels: [Channel], rest: LoomKeyframes) {
        var channels: [Channel] = []
        var rest = keyframes
        rest.sampled = false
        for name in ["opacity", "x", "y"] {
            guard let values = keyframes.values[name] else { continue }
            let sign: Double = name == "x" && mirrored ? -1 : 1
            channels.append(Channel(name: name, track: LoomKeyframeTrack(values.map { $0 * sign }, in: keyframes, named: name)))
            rest.values[name] = nil
        }
        return (channels, rest)
    }

    static func copyChannels(_ copies: LoomKeyframeCopies, alongside y: LoomKeyframeTrack) -> (offsets: [Channel], fades: [Channel])? {
        guard copies.count > 0, y.values.count == copies.spacing.count,
              copies.spacing.count == copies.counts.count, copies.counts.count == copies.alpha.count else { return nil }
        var offsets: [Channel] = []
        var fades: [Channel] = []
        offsets.reserveCapacity(copies.count - 1)
        fades.reserveCapacity(copies.count - 1)
        for index in 1 ..< copies.count {
            let offset = copies.spacing.indices.map { key -> Double in
                let count = copies.counts[key].rounded()
                return count > 1 ? -copies.spacing[key] * min(1, Double(index) / (count - 1)) : 0
            }
            let fade = copies.alpha.indices.map { key -> Double in
                let count = copies.counts[key].rounded()
                guard count > Double(index) else { return 0 }
                let weight: Double
                if let row = Int(exactly: count), copies.weights.indices.contains(row), copies.weights[row].indices.contains(index) {
                    weight = copies.weights[row][index]
                } else {
                    weight = 0
                }
                return copies.alpha[key] * weight
            }
            offsets.append(Channel(name: "copy", track: LoomKeyframeTrack(offset, alongside: y)))
            fades.append(Channel(name: "copy", track: LoomKeyframeTrack(fade, alongside: y)))
        }
        return (offsets, fades)
    }
}
