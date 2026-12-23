public struct LoomColorFilter: Hashable {
    public let saturation: Double
    public let tint: UInt32?

    public init(saturation: Double = 1, tint: UInt32? = nil) {
        self.saturation = saturation.isFinite ? max(0, min(1, saturation)) : 1
        self.tint = tint.map { $0 & 0xffffff }
    }

    public var isIdentity: Bool { saturation >= 1 && tint == nil }

    public var matrix: [[Double]] {
        let luma: [Double] = [0.299, 0.587, 0.114]
        var scale: [Double] = [1, 1, 1]
        if let tint {
            scale = [Double((tint >> 16) & 0xff) / 255, Double((tint >> 8) & 0xff) / 255, Double(tint & 0xff) / 255]
        }
        var rows: [[Double]] = []
        for output in 0..<3 {
            var row: [Double] = []
            for input in 0..<3 {
                let own: Double = output == input ? saturation : 0
                row.append((own + (1 - saturation) * luma[input]) * scale[output])
            }
            rows.append(row)
        }
        return rows
    }

    func apply(_ c: [Double]) -> [Double] {
        var filtered = matrix.map { row in min(1, max(0, row[0] * c[0] + row[1] * c[1] + row[2] * c[2])) }
        filtered.append(c[3])
        return filtered
    }
}
