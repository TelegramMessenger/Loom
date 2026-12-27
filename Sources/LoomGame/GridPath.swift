import CLoomBridge
import LoomBridge

public final class LoomGridPathfinder {
    public static let maxCells = 1 << 20
    public static let blockedValue: UInt8 = 255

    public private(set) var lastExpanded: Int = 0
    private let object = try? LoomBridgeObject(loom_grid_path_new())
    private var cells = [Int32](repeating: 0, count: 64)

    public init() {}

    public func findPath(width: Int, height: Int, blocked: [UInt8], from: SIMD2<Int32>, to: SIMD2<Int32>, diagonal: Bool = true, smooth: Bool = false, maxExpanded: Int = 1 << 20, into path: inout [SIMD2<Int32>]) -> Bool {
        path.removeAll(keepingCapacity: true)
        lastExpanded = 0
        let question = LoomGridQuestion(width: Int64(width), height: Int64(height), max_expanded: Int64(maxExpanded),
                                        from_x: from.x, from_y: from.y, to_x: to.x, to_y: to.y, diagonal: diagonal, smooth: smooth)
        guard let object else { return false }
        let found = object.use { loom_grid_path_find($0, blocked, blocked.count, question, &cells, cells.count) }
        lastExpanded = Int(found.expanded)
        guard found.state == LOOM_BRIDGE_DONE else { return false }
        if found.count * 2 > cells.count {
            cells = [Int32](repeating: 0, count: found.count * 2)
            guard object.use({ loom_grid_path_cells($0, &cells, cells.count) }) == LOOM_BRIDGE_DONE else { return false }
        }
        path.reserveCapacity(found.count)
        for at in stride(from: 0, to: found.count * 2, by: 2) { path.append(SIMD2(cells[at], cells[at + 1])) }
        return true
    }

    public static func lineIsClear(width: Int, height: Int, blocked: [UInt8], from: SIMD2<Int32>, to: SIMD2<Int32>) -> Bool {
        let question = LoomGridQuestion(width: Int64(width), height: Int64(height), max_expanded: 0,
                                        from_x: from.x, from_y: from.y, to_x: to.x, to_y: to.y, diagonal: false, smooth: false)
        return loom_grid_path_line_is_clear(blocked, blocked.count, question)
    }
}
