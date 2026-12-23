public struct SettledMemory: Codable, Equatable {
    public static let frames = 600
    private static let ending = 60
    public let peakMegabytes: Double
    public let grownMegabytes: Double

    public init(_ megabytes: [Double]) {
        guard !megabytes.isEmpty, megabytes.allSatisfy({ $0 > 0 }) else {
            (peakMegabytes, grownMegabytes) = (0, 0)
            return
        }
        let last = megabytes.suffix(Self.ending).sorted(), middle = last.count / 2
        peakMegabytes = Self.rounded(megabytes.max() ?? 0)
        grownMegabytes = Self.rounded(max(0, (last[middle] + last[(last.count - 1) / 2]) / 2 - megabytes[0]))
    }

    private static func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
}
