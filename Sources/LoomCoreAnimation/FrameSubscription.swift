public struct LoomFrameSubscription {
    public let interval: Double
    public private(set) var last: Double

    public init(interval: Double, last: Double = 0) {
        self.interval = interval
        self.last = last
    }

    public mutating func reset(at time: Double) {
        last = time
    }

    public mutating func tick(at now: Double) -> Double? {
        if last > 0, interval > 0, now - last < interval * 0.9 { return nil }
        let delta = last > 0 ? now - last : 0
        last = now
        return delta
    }
}
