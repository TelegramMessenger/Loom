#if DEBUG || LOOM_BENCH || LOOM_PORTABLE
import Foundation

enum GPUIHandle {
    static let slotBits: UInt64 = 20
    static let slotMask: UInt64 = 1 << slotBits - 1

    static func make(_ serial: UInt64, slot: Int? = nil) -> UInt64 {
        serial << slotBits | (slot.map { UInt64($0) } ?? slotMask)
    }

    static func slot(_ handle: UInt64) -> Int { Int(handle & slotMask) }
}

struct GPUIHandleSlots<Entry: AnyObject> {
    private var entries: [(handle: UInt64, entry: Entry)?] = []
    private var free: [Int] = []

    mutating func insert(_ entry: Entry, serial: UInt64) -> UInt64 {
        let slot = free.popLast() ?? entries.count
        let handle = GPUIHandle.make(serial, slot: slot)
        if slot == entries.count { entries.append((handle, entry)) } else { entries[slot] = (handle, entry) }
        return handle
    }

    func find(_ handle: UInt64) -> Entry? {
        let slot = GPUIHandle.slot(handle)
        guard slot < entries.count, let known = entries[slot], known.handle == handle else { return nil }
        return known.entry
    }

    func occupant(_ handle: UInt64) -> Entry? { entries[GPUIHandle.slot(handle)]?.entry }

    mutating func remove(_ handle: UInt64) {
        let slot = GPUIHandle.slot(handle)
        entries[slot] = nil
        free.append(slot)
    }

    mutating func removeAll() {
        entries.removeAll()
        free.removeAll()
    }
}

struct GPUIPictureUse {
    var bytes: Int
    var firstFrame: UInt64?
    var lastFrame: UInt64
    var registered = false
    var animates = false
    var looped = false
    var named = false
}

struct GPUIPictureLifetime {
    enum Fate {
        case waits, repeats, rests, leaves
    }

    static let retainedFrames: UInt64 = 2
    static let spareBytes = 8 << 20
    static let steadyFrames: UInt64 = 4
    static let loopBytes = 16 << 20
    static let loopFrames: UInt64 = 600
    static let loopSweep: UInt64 = 16
    static let preparedBytes = 16 << 20
    static let preparedFrames: UInt64 = 32

    private(set) var loopedBytes = 0

    static func waits(since lastFrame: UInt64, at frame: UInt64) -> Bool { frame - lastFrame < retainedFrames }

    mutating func fate(of picture: GPUIPictureUse, at frame: UInt64, restsAlive: () -> Bool) -> Fate {
        if Self.waits(since: picture.lastFrame, at: frame) { return .waits }
        if picture.registered, picture.animates, picture.looped || loopedBytes + picture.bytes <= Self.loopBytes, restsAlive() || picture.named {
            if !picture.looped { loopedBytes += picture.bytes }
            return .repeats
        }
        guard picture.registered, let first = picture.firstFrame, picture.lastFrame - first >= Self.steadyFrames,
              picture.bytes <= Self.spareBytes / 4, restsAlive() else { return .leaves }
        return .rests
    }

    mutating func forgetLoop(_ bytes: Int) { loopedBytes -= bytes }

    static func surplus<Key>(_ spare: [(key: Key, use: GPUIPictureUse)]) -> [Key] {
        var bytes = spare.reduce(0) { $0 + $1.use.bytes }
        guard bytes > spareBytes else { return [] }
        var oldest: [Key] = []
        for (key, use) in spare.sorted(by: { $0.use.lastFrame < $1.use.lastFrame }) {
            oldest.append(key)
            bytes -= use.bytes
            if bytes <= spareBytes { break }
        }
        return oldest
    }

    static func sweepsLoops(at frame: UInt64) -> Bool { frame % loopSweep == 0 }

    static func endsLoop(_ picture: GPUIPictureUse, at frame: UInt64, isAlive: Bool) -> Bool {
        frame - picture.lastFrame >= loopFrames || !isAlive && !picture.named
    }

    static func preparedSurplus<Key>(_ entries: [(key: Key, bytes: Int, lastFrame: UInt64)], extraBytes: Int = 0) -> [Key] {
        var bytes = entries.reduce(extraBytes) { $0 + $1.bytes }
        guard bytes > preparedBytes else { return [] }
        var oldest: [Key] = []
        for entry in entries.sorted(by: { $0.lastFrame < $1.lastFrame }) {
            oldest.append(entry.key)
            bytes -= entry.bytes
            if bytes <= preparedBytes { break }
        }
        return oldest
    }

    static func sweepsPrepared(at frame: UInt64) -> Bool { frame % (preparedFrames / 4) == 0 }

    static func endsPrepared(since lastFrame: UInt64, at frame: UInt64) -> Bool { frame - lastFrame >= preparedFrames }
}
#endif
