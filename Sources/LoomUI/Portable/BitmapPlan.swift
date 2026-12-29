import CLoomBridge
import Foundation

struct LoomBitmapPlan {
    static let ownedLimit = loom_bitmap_owned_limit()

    let bytesPerRow: Int
    let reusesSurface: Bool

    init?(width: Int, height: Int, bitsPerComponent: Int = 8) {
        let plan = loom_bitmap_plan(width, height, bitsPerComponent)
        guard plan.known else { return nil }
        bytesPerRow = plan.bytes_per_row
        reusesSurface = plan.reuses_surface
    }

    static func rowBytes(_ width: Int, bytesPerPixel: Int = 4) -> Int {
        let row = loom_bitmap_row_bytes(width, bytesPerPixel)
        precondition(row.known)
        return row.value
    }

    static func canvasWidth(_ width: Int, height: Int, sharingStride: Bool) -> Int {
        loom_bitmap_canvas_width(width, height, sharingStride)
    }

    static func side(_ points: CGFloat, scale: CGFloat) -> Int {
        Int(loom_bitmap_side(Double(points), Double(scale)))
    }

    static func holds(_ byteCount: Int, width: Int, height: Int, bytesPerRow: Int) -> Bool {
        loom_bitmap_holds(byteCount, width, height, bytesPerRow)
    }

    static func offset(of point: CGPoint, scale: CGFloat, width: Int, height: Int, bytesPerRow: Int) -> Int? {
        let offset = loom_bitmap_offset(Double(point.x), Double(point.y), Double(scale), width, height, bytesPerRow)
        return offset.known ? offset.value : nil
    }
}

struct LoomLineExtent: Equatable {
    var width: CGFloat
    var ascent: CGFloat
    var descent: CGFloat

    var height: CGFloat { ascent + descent }
}

struct LoomLineBitmapPlan: Equatable {
    let scale: CGFloat
    let width: Int
    let height: Int

    init(_ line: LoomLineExtent, scale: CGFloat) {
        let plan = loom_bitmap_line(Double(line.width), Double(line.height), Double(scale))
        self.scale = CGFloat(plan.scale)
        width = Int(plan.width)
        height = Int(plan.height)
    }

    var size: CGSize { CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) }
}

final class LoomBitmapPool<Key: Hashable, Surface> {
    final class Slot {
        let key: Key
        fileprivate var surfaces: [Surface] = []

        fileprivate init(_ key: Key) { self.key = key }
    }

    private let lock = NSLock()
    private let limit: Int
    private let perSlot: Int
    private var slots: [Key: Slot] = [:]
    private var recent: Slot?

    init(limit: Int, perSlot: Int = 4) {
        self.limit = limit
        self.perSlot = max(1, perSlot)
    }

    func take(_ key: Key) -> (slot: Slot, surface: Surface?) {
        lock.lock()
        defer { lock.unlock() }
        let slot: Slot
        if let recent, recent.key == key {
            slot = recent
        } else if let known = slots[key] {
            slot = known
            recent = known
        } else {
            if slots.count >= limit { slots.removeAll(keepingCapacity: true) }
            slot = Slot(key)
            slots[key] = slot
            recent = slot
        }
        return (slot, slot.surfaces.popLast())
    }

    func put(_ surface: Surface, in slot: Slot) {
        lock.lock()
        if slot.surfaces.count < perSlot { slot.surfaces.append(surface) }
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        slots.removeAll(keepingCapacity: false)
        recent = nil
        lock.unlock()
    }
}
