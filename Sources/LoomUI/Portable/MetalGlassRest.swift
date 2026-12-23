struct MetalGlassFrameWatch {
    static let idleLimit = 30

    private(set) var idleFrames = 0

    mutating func rests(drawn: Int, busy: Bool) -> Bool {
        idleFrames = drawn > 0 || busy ? 0 : idleFrames + 1
        guard idleFrames > Self.idleLimit else { return false }
        idleFrames = 0
        return true
    }
}

struct MetalGlassTextureRelease {
    private var lastUse = 0.0
    private var isWaiting = false

    mutating func used(at now: Double, delay: Double) -> Double? {
        lastUse = now
        guard !isWaiting else { return nil }
        isWaiting = true
        return delay
    }

    mutating func waited(until now: Double, delay: Double) -> Double? {
        let quiet = now - lastUse
        isWaiting = quiet < delay
        return isWaiting ? delay - quiet : nil
    }
}
