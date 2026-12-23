public enum LoomTrackSampling {
    public static func value(_ values: [Double], times: [Double]? = nil, at fraction: Double) -> Double {
        guard values.count > 1 else { return values.first ?? 0 }
        let keyTimes = times?.count == values.count ? times! : (0..<values.count).map { Double($0) / Double(values.count - 1) }
        if fraction <= keyTimes[0] { return values[0] }
        for i in 1..<values.count where fraction <= keyTimes[i] {
            let span = keyTimes[i] - keyTimes[i - 1]
            let t = span > 0 ? (fraction - keyTimes[i - 1]) / span : 1
            return values[i - 1] + (values[i] - values[i - 1]) * t
        }
        return values[values.count - 1]
    }
}
