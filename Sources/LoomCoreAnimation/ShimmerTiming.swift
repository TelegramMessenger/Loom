/// How the band of a shimmer moves over its host.
public struct LoomShimmerTiming: Equatable, Sendable {
    public let keyPath: String
    public let travel: Double
    /// How long one pass takes.
    public let duration: Double
    /// A pass repeats after this time. Without it, passes follow each other.
    public let period: Double?
    /// The start shared by all bands without a period, so that they stay in step.
    public let beginTime: Double?

    public init(vertical: Bool, travel: Double, duration: Double, isStatic: Bool, period: Double) {
        keyPath = vertical ? "position.y" : "position.x"
        self.travel = travel
        self.duration = duration
        self.period = isStatic ? period : nil
        beginTime = isStatic ? nil : 1
    }
}
