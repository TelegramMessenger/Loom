public struct GlassSegmentedSelection {
    private var applied: Int?
    private var released: Int?

    public init(_ selected: Int?) {
        applied = selected
    }

    public mutating func release(_ index: Int) { released = index }
    public mutating func forgetRelease() { released = nil }

    public mutating func follow(_ selected: Int, isPressed: Bool) -> (index: Int, animated: Bool)? {
        guard !isPressed else { return nil }
        defer {
            released = nil
            applied = selected
        }
        return selected != (released ?? applied) ? (selected, applied != nil) : nil
    }
}
