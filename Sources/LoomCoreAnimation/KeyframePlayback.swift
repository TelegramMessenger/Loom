public struct LoomKeyframePlayback {
    public private(set) var played = false
    public private(set) var completionOwner: Int?

    public init() {}

    @discardableResult
    public mutating func mirrored(_ index: Int, _ success: Bool) -> Bool {
        guard success else { return false }
        played = true
        guard completionOwner == nil else { return false }
        completionOwner = index
        return true
    }
}
