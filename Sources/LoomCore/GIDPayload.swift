import LoomGame

enum LoomGIDPayload {
    static func decode(_ source: String, count: Int) -> [UInt32]? {
        LoomTilemap.canonicalGids(source, count: count)
    }
}
