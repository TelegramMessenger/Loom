public struct LoomFrameRateRange: Equatable, Sendable {
    public var minimum: Float
    public var maximum: Float
    public var preferred: Float? {
        get { preferredRate }
        set { preferredRate = newValue == 0 ? nil : newValue }
    }

    private var preferredRate: Float?

    public init(minimum: Float, maximum: Float, preferred: Float?) {
        self.minimum = minimum
        self.maximum = maximum
        preferredRate = preferred == 0 ? nil : preferred
    }

    public static let `default` = LoomFrameRateRange(minimum: 0, maximum: 0, preferred: nil)
}
