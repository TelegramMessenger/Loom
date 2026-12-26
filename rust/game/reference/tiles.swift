import Foundation

struct Random {
    var state: UInt64
    mutating func below(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(limit))
    }
    mutating func extreme() -> Int { below(10) < 7 ? below(221) - 20 : extremes[below(extremes.count)] }
    mutating func size() -> Int { below(100) < 97 ? 1 + below(40) : extremes[below(extremes.count)] }
    mutating func number() -> Float { below(20) < 19 ? Float(below(33)) / 16 - 0.5 : floats[below(floats.count)] }
    mutating func gid() -> UInt32 {
        switch below(6) {
        case 0: return 0
        case 1: return UInt32(below(1 << 32))
        case 2: return UInt32(1 + below(40)) | UInt32(below(16)) << 28
        default: return UInt32(1 + below(40))
        }
    }
}

let extremes = [0, -1, 1, 2, 63, 64, 65, 4095, 4096, 4097, 1 << 20, (1 << 20) + 1, Int(Int32.max), Int(Int32.min), .max, .min, .max / 2]
let floats: [Float] = [.nan, .infinity, -.infinity, 1e30, -1e30, 1e-30, 1e7, -0.0]
let collisions: [LoomTileCollision] = [.none, .solid, .oneWay, .slopeRight, .slopeLeft, .custom]

struct Hash {
    var value: UInt64 = 0xCBF2_9CE4_8422_2325
    var nans = 0
    mutating func add(_ word: UInt64) { value = (value ^ word) &* 0x100_0000_01B3 }
    mutating func add(_ number: Int) { add(UInt64(bitPattern: Int64(number))) }
    mutating func add(_ text: String) { for byte in text.utf8 { add(UInt64(byte)) } }
    mutating func add(_ rect: LoomTileRect) { for side in [rect.x, rect.y, rect.width, rect.height] { add(side) } }
    mutating func add(_ number: Float) {
        if number.isNaN { nans += 1 }
        add(number.isNaN ? 1 : UInt64(number.bitPattern))
    }
}

func odd(_ random: inout Random) -> LoomTilemap {
    let width = random.size(), height = random.size()
    let tilesets = (0..<(random.below(50) == 0 ? 33 : 1 + random.below(3))).map { _ -> LoomTileset in
        var tiles: [UInt32: LoomTileInfo] = [:]
        for _ in 0..<4 + random.below(16) {
            let shapes = (0..<random.below(3)).map { _ in LoomTilePolygon((0..<random.below(11)).map { _ in
                let x = random.number()
                return SIMD2(x, random.number())
            }) }
            let local = random.below(40) == 0 ? random.gid() : UInt32(random.below(41))
            let collision = collisions[random.below(6)]
            tiles[local] = LoomTileInfo(collision: collision, shapes: shapes, trigger: random.below(3) == 0 ? ["", "a", "\u{E9}", "e\u{301}", "door"][random.below(5)] : nil)
        }
        let first = random.below(5) == 0 ? random.gid() : UInt32(1 + random.below(20))
        let tileWidth = random.extreme(), tileHeight = random.extreme(), columns = random.extreme(), count = random.below(4) == 0 ? random.extreme() : random.below(60)
        let margin = random.extreme(), spacing = random.extreme()
        return LoomTileset(firstGid: first, image: "", tileWidth: tileWidth, tileHeight: tileHeight, columns: columns, tileCount: count, margin: margin, spacing: spacing, tiles: tiles)
    }
    let layers = (0..<(random.below(50) == 0 ? 17 : 1 + random.below(3))).map { _ -> LoomTileLayer in
        let wide = random.below(10) < 7 ? width : random.size(), high = random.below(10) < 7 ? height : random.size()
        var count = wide > 0 && high > 0 && wide <= 65 && high <= 65 ? wide * high : random.below(17)
        if random.below(8) == 0 { count = max(0, count + random.below(7) - 3) }
        let same = random.below(3) == 0
        var gid = random.gid()
        let gids = (0..<count).map { _ -> UInt32 in
            if !same || random.below(6) == 0 { gid = random.gid() }
            return gid
        }
        return LoomTileLayer(name: "", width: wide, height: high, gids: gids, collides: random.below(10) < 8)
    }
    let tileWidth = random.extreme()
    return LoomTilemap(width: width, height: height, tileWidth: tileWidth, tileHeight: random.extreme(), tilesets: tilesets, layers: layers)
}

func level(_ width: Int, _ height: Int, _ count: Int, _ random: inout Random, first: UInt32) -> LoomTilemap {
    let corner = LoomTilePolygon([SIMD2(0, 0.5), SIMD2(0.5, 0.25), SIMD2(1, 0.5), SIMD2(1, 1), SIMD2(0, 1)])
    let tiles: [UInt32: LoomTileInfo] = [
        0: LoomTileInfo(collision: .solid), 1: LoomTileInfo(collision: .oneWay), 2: LoomTileInfo(collision: .slopeRight),
        3: LoomTileInfo(collision: .slopeLeft), 4: LoomTileInfo(collision: .custom, shapes: [corner]), 5: LoomTileInfo(trigger: "water"),
        6: LoomTileInfo(collision: .oneWay, trigger: "ladder"), 200: LoomTileInfo(collision: .solid),
    ]
    let tileset = LoomTileset(firstGid: first, image: "", tileWidth: 16, tileHeight: 16, columns: 16, tileCount: 256, tiles: tiles)
    let layers = (0..<count).map { layer -> LoomTileLayer in
        var gids = [UInt32](repeating: 0, count: width * height)
        var ground = height / 2
        for x in 0..<width {
            let turn = random.below(8)
            let before = ground
            if turn == 0 { ground = max(1, ground - 1) }
            if turn == 1 { ground = min(height - 1, ground + 1) }
            for y in ground..<height { gids[y * width + x] = first + (random.below(9) == 0 ? 200 : 0) }
            if ground < before { gids[ground * width + x] = first + 2 }
            if ground > before && before < height { gids[before * width + x] = random.below(2) == 0 ? first + 3 : (first + 2) | LoomTilemap.flipHorizontal }
        }
        for _ in 0..<width * height / 300 {
            let x = random.below(width), y = random.below(height), tile = random.below(8), wide = 1 + random.below(12), high = 1 + random.below(4)
            for row in y..<min(height, y + (tile == 1 ? 1 : high)) {
                for column in x..<min(width, x + wide) { gids[row * width + column] = tile == 7 ? 0 : first + UInt32(tile) }
            }
        }
        return LoomTileLayer(name: "", width: width, height: height, gids: gids, collides: layer != 1)
    }
    return LoomTilemap(width: width, height: height, tileWidth: 16, tileHeight: 16, tilesets: [tileset], layers: layers)
}

func write(_ name: String, _ found: LoomTileColliders) {
    var hash = Hash()
    for rect in found.solids + found.oneWays { hash.add(rect) }
    for polygon in found.polygons {
        hash.add(polygon.count)
        for point in polygon {
            hash.add(point.x)
            hash.add(point.y)
        }
    }
    for trigger in found.triggers {
        hash.add(trigger.name)
        hash.add(trigger.rect)
    }
    print("\(name) \(found.solids.count) \(found.oneWays.count) \(found.polygons.count) \(found.triggers.count) \(found.tileCount) \(hash.nans) \(hash.value)")
}

func write(_ gids: [UInt32]?) -> String {
    guard let gids else { return "none" }
    var hash = Hash()
    for gid in gids { hash.add(UInt64(gid)) }
    return "\(gids.count) \(hash.value)"
}

func questions(_ map: inout LoomTilemap, _ random: inout Random) {
    var hash = Hash()
    for _ in 0..<12 {
        let x = random.below(3) == 0 ? random.extreme() : random.below(26), y = random.below(3) == 0 ? random.extreme() : random.below(26)
        let layer = random.below(5), gid = random.gid()
        hash.add(UInt64(map.collision(x, y).rawValue))
        hash.add(map.cellBlocksPath(x, y) ? 1 : 0)
        if map.layers.indices.contains(layer) { hash.add(UInt64(map.layers[layer].gid(x, y))) }
        let found = map.tileset(for: gid)
        hash.add(found?.index ?? -1)
        hash.add(UInt64(found?.local ?? 0))
        hash.add(UInt64(map.info(for: gid)?.collision.rawValue ?? 9))
        if let tileset = map.tilesets.first {
            let frame = tileset.sourceRect(local: random.gid())
            for side in [frame.x, frame.y, frame.width, frame.height] { hash.add(side) }
        }
        map.setGid(layer: layer, x: x, y: y, gid: gid)
    }
    print("ask \(hash.value)")
}

func texts(_ random: inout Random) {
    let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=\n -_".utf8)
    let gids = (0..<random.below(40)).flatMap { _ -> [UInt32] in
        let gid = random.gid()
        return [UInt32](repeating: gid, count: gid % 5 == 0 ? 201 : 1)
    }
    let map = LoomTilemap(width: 1, height: 1, tileWidth: 1, tileHeight: 1, layers: [LoomTileLayer(name: "", width: 1, height: 1, gids: gids)])
    var text = map.encodedGids(layer: 0)
    print("encode \(text)")
    var count = gids.count
    switch random.below(12) {
    case 0: count = random.below(300)
    case 1: text = String(decoding: (0..<random.below(40)).map { _ in letters[random.below(letters.count)] }, as: UTF8.self)
    case 2, 3:
        var bytes = Array(text.utf8)
        for _ in 0...random.below(3) where !bytes.isEmpty { bytes[random.below(bytes.count)] = letters[random.below(letters.count)] }
        text = String(decoding: bytes, as: UTF8.self)
    case 4: text = Data((0..<random.below(30)).map { _ in UInt8(random.below(3) == 0 ? random.below(256) : random.below(4)) }).base64EncodedString()
    default: break
    }
    let loose = Data(base64Encoded: text).map { $0.base64EncodedString() != text } ?? false
    print("decode " + write(LoomTilemap.decodeGids(text, count: count)) + (loose ? " loose" : ""))
    let characters: [Character] = ["#", "=", ".", " ", "#", "=", ".", "x", "é", "ж", "👍🏽", "\r\n", "?", "\r", "e\u{301}"]
    let kinds = [4, 7, 8, 8, 15][random.below(5)]
    let rows = (0..<random.below(9)).map { _ in String((0..<random.below(random.below(90) == 0 ? 5000 : 12)).map { _ in characters[random.below(kinds)] }) }
    var legend: [Character: UInt32] = [:]
    for character in characters.dropLast(random.below(3)) where random.below(10) < 9 { legend[character] = random.gid() }
    do {
        let found = try LoomTilemap.ascii(rows: rows, legend: legend)
        print("ascii \(found.width) \(found.height) " + write(found.gids))
    } catch {
        var hash = Hash()
        hash.add("\(error)")
        print("ascii refused \(hash.value)")
    }
}

func answers(_ count: Int, _ seed: UInt64) {
    var random = Random(state: seed)
    for index in 0..<count {
        var map: LoomTilemap
        if index % 50 == 7 {
            let sides = [(1, 1), (64, 64), (65, 33), (128, 20), (300, 200), (1, 4096), (4096, 256), (200, 63)][random.below(8)]
            let first = [1, 1, 5000, 200_000_000][random.below(4)]
            map = level(sides.0, sides.1, 1 + random.below(3), &random, first: UInt32(first))
        } else {
            map = odd(&random)
        }
        print("map \(map.width) \(map.height) \(map.layers.count) \(map.tilesets.count)")
        write("whole", map.colliders())
        let table = LoomTileCodeTable(map, cells: 256)
        for _ in 0..<3 {
            let wild = random.below(5) == 0, wide = min(max(map.width, 1), 4096), high = min(max(map.height, 1), 4096)
            let sides = [wide, high, wide + 9, high + 9].map { wild ? random.extreme() : random.below($0) - 3 }
            let area = LoomTileRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
            write("area", map.colliders(region: area))
            let chunk = LoomTileRect(x: random.below(wide) & ~15, y: random.below(high) & ~15, width: 16, height: 16)
            write("chunk", map.colliders(region: chunk, codeTable: table))
            questions(&map, &random)
        }
        print("blocked " + write(map.blockedGrid().map { UInt32($0) }))
        texts(&random)
        fflush(stdout)
    }
}

func report(_ name: String, _ count: Int, _ work: (Int) -> Void) {
    let times = (0..<count).map { index -> Double in
        let start = DispatchTime.now().uptimeNanoseconds
        work(index)
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
    }.sorted()
    print("\(name) \(times[count / 2]) \(times[count - 1])")
}

func noise(_ side: Int, _ random: inout Random, kinds: Int) -> LoomTilemap {
    var map = level(side, side, 1, &random, first: 1)
    map.layers[0].gids = (0..<side * side).map { _ in
        let roll = random.below(100)
        return kinds == 1 ? 1 : roll < 45 ? 1 : roll < 50 ? 2 : roll < 52 ? 3 : roll < 53 ? 6 : 0
    }
    return map
}

var sink = 0

func measure(_ only: String, _ scale: Int) {
    var random = Random(state: 1)
    let scenes = [
        ("level", level(512, 512, 3, &random, first: 1)), ("far", level(512, 512, 3, &random, first: 200_000_000)),
        ("noise", noise(512, &random, kinds: 4)), ("full", noise(1024, &random, kinds: 1)),
    ]
    for (scene, original) in scenes {
        var map = original
        func wants(_ name: String) -> Bool { only == "all" || only == name || only == "\(scene)-\(name)" }
        let table = LoomTileCodeTable(map, cells: 256), side = map.width
        let edits = (0..<4096).map { _ in (random.below(side), random.below(side), UInt32(random.below(8))) }
        if wants("whole") { report("\(scene)-whole", 60 * scale) { _ in sink += map.colliders().tileCount } }
        if wants("chunks") {
            report("\(scene)-chunks", 20 * scale) { _ in
                for y in stride(from: 0, to: side, by: 16) {
                    for x in stride(from: 0, to: side, by: 16) {
                        sink += map.colliders(region: LoomTileRect(x: x, y: y, width: 16, height: 16), codeTable: table).tileCount
                    }
                }
            }
        }
        if wants("blocked") { report("\(scene)-blocked", 60 * scale) { _ in sink += map.blockedGrid().count } }
        if wants("ask") {
            report("\(scene)-ask", 100 * scale) { _ in
                for (x, y, _) in edits { sink += Int(map.collision(x, y).rawValue) + (map.cellBlocksPath(x, y) ? 1 : 0) }
            }
        }
        if wants("encode") { report("\(scene)-encode", 60 * scale) { _ in sink += map.encodedGids(layer: 0).utf8.count } }
        let text = map.encodedGids(layer: 0)
        if wants("decode") { report("\(scene)-decode", 60 * scale) { _ in sink += LoomTilemap.decodeGids(text, count: side * side)!.count } }
        if wants("edit") {
            report("\(scene)-edit", 4000 * scale) { index in
                let (x, y, tile) = edits[index % 4096]
                map.setGid(layer: 0, x: x, y: y, gid: tile == 0 ? 0 : map.tilesets[0].firstGid + tile - 1)
                sink += map.colliders(region: LoomTileRect(x: x & ~15, y: y & ~15, width: 16, height: 16), codeTable: table).tileCount
            }
        }
    }
    let characters: [Character] = ["#", "=", ".", " "]
    let rows = (0..<256).map { _ in String((0..<256).map { _ in characters[random.below(4)] }) }
    if only == "all" || only == "ascii" { report("ascii", 60 * scale) { _ in sink += try! LoomTilemap.ascii(rows: rows, legend: ["#": 1, "=": 2]).gids.count } }
    if sink == 0 { print("nothing") }
}

if let count = Int(CommandLine.arguments[1]) { answers(count, UInt64(CommandLine.arguments[2])!) } else { measure(CommandLine.arguments[1], Int(CommandLine.arguments[2])!) }
