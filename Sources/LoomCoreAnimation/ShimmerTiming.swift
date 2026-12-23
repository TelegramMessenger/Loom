public struct LoomShimmerTiming: Equatable, Sendable {
    public let keyPath: String
    public let travel: Double
    public let duration: Double
    public let period: Double?
    public let beginTime: Double?

    public init(vertical: Bool, travel: Double, duration: Double, isStatic: Bool, period: Double) {
        keyPath = vertical ? "position.y" : "position.x"
        self.travel = travel
        self.duration = duration
        self.period = isStatic ? period : nil
        beginTime = isStatic ? nil : 1
    }
}
