enum SoftStep {
    static let interval: Float = 1 / 240

    static func gasCompliance(current: Float, rest: Float, floor: Float, compressibility: Float) -> Float {
        current < floor ? 0 : compressibility / max(current / rest, 0.1)
    }
}
