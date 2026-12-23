public struct LoomStrokeDash: Hashable {
    public let pattern: [Double]
    public let phase: Double

    public init(pattern: [Double], phase: Double) {
        self.pattern = pattern
        self.phase = phase
    }

    public init?(_ value: Value) {
        let list: [Value]?
        switch value {
        case let .list(lengths):
            list = lengths
            phase = 0
        case let .record(fields):
            list = (fields["pattern"] ?? fields["value"])?.asList
            phase = Double(fields["phase"]?.asCoordinate ?? 0)
        default: return nil
        }
        guard let list, !list.isEmpty else { return nil }
        pattern = list.map { max(0, Double($0.asCoordinate ?? 0)) }
    }
}

public struct LoomStrokeOverride: Equatable {
    public let trim: StrokeTrim
    public let dash: LoomStrokeDash?
    public let cap: String
    public let join: String

    public init?(_ style: ElementStyle) {
        guard style.stroke != .null || style.dash != .null || !style.lineCap.isEmpty || !style.lineJoin.isEmpty else { return nil }
        trim = StrokeTrim(style.stroke)
        dash = LoomStrokeDash(style.dash)
        cap = style.lineCap
        join = style.lineJoin
    }
}
