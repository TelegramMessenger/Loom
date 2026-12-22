import LoomGame

struct TiledChunk {
    typealias Extent = (x: Int, y: Int, width: Int, height: Int)

    let object: LoomTiledParser.Object
    let x: Int
    let y: Int
    let width: Int
    let height: Int

    init(_ entry: Any) throws {
        guard let object = entry as? LoomTiledParser.Object else { throw LoomTilemapError("chunk must be an object") }
        let positions = -LoomTiled.maxChunkPosition...LoomTiled.maxChunkPosition
        self.object = object
        x = try LoomTiledParser.requiredInt(object, "x", positions, strict: true)
        y = try LoomTiledParser.requiredInt(object, "y", positions, strict: true)
        width = try LoomTiledParser.requiredInt(object, "width", 1...LoomTilemap.maxSide, strict: true)
        height = try LoomTiledParser.requiredInt(object, "height", 1...LoomTilemap.maxSide, strict: true)
    }

    static func extent(of layers: [Any], depth: Int) throws -> Extent? {
        guard depth <= LoomTiled.maxGroupDepth else { throw LoomTilemapError("layer groups nest deeper than \(LoomTiled.maxGroupDepth)") }
        var result: Extent?
        for case let layer as LoomTiledParser.Object in layers {
            switch try LoomTiledParser.string(layer, "type") {
            case "group":
                result = union(result, try extent(of: LoomTiledParser.array(layer, "layers") ?? [], depth: depth + 1))
            case "tilelayer":
                for entry in try LoomTiledParser.array(layer, "chunks") ?? [] {
                    let chunk = try TiledChunk(entry)
                    result = union(result, (chunk.x, chunk.y, chunk.width, chunk.height))
                }
            default:
                continue
            }
        }
        return result
    }

    private static func union(_ first: Extent?, _ second: Extent?) -> Extent? {
        guard let first, let second else { return first ?? second }
        let x = min(first.x, second.x), y = min(first.y, second.y)
        return (x, y, max(first.x + first.width, second.x + second.width) - x, max(first.y + first.height, second.y + second.height) - y)
    }
}
