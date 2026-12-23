import Foundation
import LoomSIMD

public struct LoomTileRect: Equatable {
    public var x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct LoomTileColliders: Equatable {
    public var solids: [LoomTileRect]
    public var oneWays: [LoomTileRect]
    public var polygons: [[SIMD2<Float>]]
    public var triggers: [(name: String, rect: LoomTileRect)]
    public var tileCount: Int

    public init(solids: [LoomTileRect] = [], oneWays: [LoomTileRect] = [], polygons: [[SIMD2<Float>]] = [], triggers: [(name: String, rect: LoomTileRect)] = [], tileCount: Int = 0) {
        self.solids = solids
        self.oneWays = oneWays
        self.polygons = polygons
        self.triggers = triggers
        self.tileCount = tileCount
    }

    public static func == (lhs: LoomTileColliders, rhs: LoomTileColliders) -> Bool {
        guard lhs.solids == rhs.solids, lhs.oneWays == rhs.oneWays, lhs.polygons == rhs.polygons, lhs.tileCount == rhs.tileCount, lhs.triggers.count == rhs.triggers.count else { return false }
        for (left, right) in zip(lhs.triggers, rhs.triggers) where left.name != right.name || left.rect != right.rect {
            return false
        }
        return true
    }
}

extension LoomTilemap {
    static let slopeRightTriangle: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 0), SIMD2(1, 1)]
    static let slopeLeftTriangle: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 1), SIMD2(0, 1)]

    public func colliders() -> LoomTileColliders {
        colliders(region: LoomTileRect(x: 0, y: 0, width: width, height: height))
    }

    public func colliders(region: LoomTileRect) -> LoomTileColliders {
        colliders(region: region, codeTable: nil)
    }

    package func colliders(region: LoomTileRect, codeTable: LoomTileCodeTable?) -> LoomTileColliders {
        var result = LoomTileColliders()
        guard Self.cellCount(width: width, height: height) != nil, layers.count <= Self.maxLayers,
              tilesets.count <= Self.maxTilesets else { return result }
        let left = max(0, region.x)
        let top = max(0, region.y)
        let right = Self.clippedEnd(region.x, region.width, limit: width)
        let bottom = Self.clippedEnd(region.y, region.height, limit: height)
        guard right > left, bottom > top else { return result }
        let regionWidth = right - left
        let regionHeight = bottom - top
        let count = regionWidth * regionHeight
        let table = codeTable ?? LoomTileCodeTable(self, cells: count)
        guard !table.isEmpty else { return result }
        var labels = [UInt32](repeating: 0, count: count)
        var winners = [UInt32](repeating: 0, count: count)
        let collisionBits = LoomTileCodeTable.collisionBits
        let triggerBits = ~collisionBits
        var firstLayer = true

        for layer in layers {
            let columnEnd = min(layer.width, right)
            let rowEnd = min(layer.height, bottom)
            guard columnEnd > left, rowEnd > top, layer.hasValidExtent else { continue }
            let layerWidth = layer.width
            let collisionMask: UInt32 = layer.collides ? LoomTileCodeTable.collisionBits : 0
            let gids = layer.gids
            var y = top
            while y < rowEnd {
                var source = y * layerWidth + left
                let sourceRowEnd = y * layerWidth + columnEnd
                var target = (y - top) * regionWidth
                y += 1
                while source < sourceRowEnd {
                    let gid = gids[source]
                    let cell = target
                    source += 1
                    target += 1
                    let code = table.lookup(gid & LoomTilemap.gidMask)
                    let collision = code & collisionMask
                    let previous = firstLayer ? 0 : labels[cell]
                    let trigger = previous & triggerBits == 0 ? code & triggerBits : previous & triggerBits
                    if firstLayer || collision & LoomTileCodeTable.strengthBits > previous & LoomTileCodeTable.strengthBits {
                        labels[cell] = trigger | collision
                        winners[cell] = gid
                    } else {
                        labels[cell] = trigger | (previous & collisionBits)
                    }
                }
            }
            firstLayer = false
        }

        let solid = LoomTileCodeTable.code(.solid)
        let oneWay = LoomTileCodeTable.code(.oneWay)
        let slopeRight = LoomTileCodeTable.code(.slopeRight)
        let slopeLeft = LoomTileCodeTable.code(.slopeLeft)
        let custom = LoomTileCodeTable.code(.custom)
        var tileCount = 0
        var y = 0
        while y < regionHeight {
            let row = y * regionWidth
            var x = 0
            while x < regionWidth {
                let value = labels[row + x] & collisionBits
                if value == 0 {
                    x += 1
                    continue
                }
                if value == solid {
                    let rect = Self.takeRect(&labels, label: solid, mask: collisionBits, width: regionWidth, height: regionHeight, x: x, y: y, left: left, top: top)
                    result.solids.append(rect)
                    tileCount += rect.width * rect.height
                    x += rect.width
                    continue
                }
                if value == oneWay {
                    var end = x + 1
                    while end < regionWidth && labels[row + end] & collisionBits == oneWay { end += 1 }
                    result.oneWays.append(LoomTileRect(x: left + x, y: top + y, width: end - x, height: 1))
                    tileCount += end - x
                    x = end
                    continue
                }
                tileCount += 1
                let gid = winners[row + x]
                if value == slopeRight || value == slopeLeft {
                    appendPolygon(value == slopeRight ? Self.slopeRightTriangle : Self.slopeLeftTriangle, gid: gid, x: left + x, y: top + y, into: &result.polygons)
                } else if value == custom, let info = info(for: gid) {
                    for shape in info.shapes where shape.points.count >= 3 && shape.points.count <= 8 {
                        appendPolygon(shape.points, gid: gid, x: left + x, y: top + y, into: &result.polygons)
                    }
                }
                x += 1
            }
            y += 1
        }
        result.tileCount = tileCount

        if !table.triggerNames.isEmpty {
            for y in 0..<regionHeight {
                let row = y * regionWidth
                var x = 0
                while x < regionWidth {
                    let label = labels[row + x] & triggerBits
                    if label == 0 { x += 1; continue }
                    let rect = Self.takeRect(&labels, label: label, mask: triggerBits, width: regionWidth, height: regionHeight, x: x, y: y, left: left, top: top)
                    x += rect.width
                    result.triggers.append((table.triggerNames[Int(label >> 8) - 1], rect))
                }
            }
        }
        return result
    }

    static func clippedEnd(_ start: Int, _ length: Int, limit: Int) -> Int {
        let sum = start.addingReportingOverflow(max(0, length))
        return sum.overflow ? limit : min(limit, sum.partialValue)
    }

    func appendPolygon(_ points: [SIMD2<Float>], gid: UInt32, x: Int, y: Int, into polygons: inout [[SIMD2<Float>]]) {
        let flip = LoomTileFlip(gid)
        let scale: SIMD2<Float>
        if let found = tileset(for: gid), tileWidth > 0, tileHeight > 0 {
            let tileset = tilesets[found.index]
            scale = SIMD2(Float(max(1, tileset.tileWidth)) / Float(tileWidth), Float(max(1, tileset.tileHeight)) / Float(tileHeight))
        } else {
            scale = SIMD2(1, 1)
        }
        let origin = SIMD2<Float>(Float(x), Float(y) + 1 - scale.y)
        var placed = points.map { flip.apply($0) * scale + origin }
        if Self.signedArea(placed) < 0 { placed.reverse() }
        polygons.append(placed)
    }

    static func signedArea(_ points: [SIMD2<Float>]) -> Float {
        guard let origin = points.first, let last = points.last else { return 0 }
        var area: Float = 0
        var previous = last - origin
        for point in points {
            let relative = point - origin
            area += previous.x * relative.y - relative.x * previous.y
            previous = relative
        }
        return area * 0.5
    }

    @inline(__always) private static func takeRect(_ labels: inout [UInt32], label: UInt32, mask: UInt32, width: Int, height: Int, x: Int, y: Int, left: Int, top: Int) -> LoomTileRect {
        let start = y * width + x
        let rowEnd = (y + 1) * width
        var end = start + 1
        while end < rowEnd && labels[end] & mask == label { end += 1 }
        let rectWidth = end - start
        var bottom = y + 1
        var belowStart = start + width
        extend: while bottom < height {
            let belowEnd = belowStart + rectWidth
            var i = belowStart
            while i < belowEnd {
                if labels[i] & mask != label { break extend }
                i += 1
            }
            i = belowStart
            while i < belowEnd {
                labels[i] &= ~mask
                i += 1
            }
            belowStart += width
            bottom += 1
        }
        return LoomTileRect(x: left + x, y: top + y, width: rectWidth, height: bottom - y)
    }
}
