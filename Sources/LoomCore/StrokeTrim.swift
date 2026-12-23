public struct StrokeTrim: Equatable {
    public let start: Double
    public let end: Double

    public init(_ stroke: Value) {
        if case let .record(fields) = stroke {
            start = max(0, min(1, fields["start"]?.asDouble ?? 0))
            end = max(0, min(1, fields["end"]?.asDouble ?? fields["value"]?.asDouble ?? 1))
        } else {
            start = 0
            end = max(0, min(1, stroke.asDouble ?? 1))
        }
    }
}
