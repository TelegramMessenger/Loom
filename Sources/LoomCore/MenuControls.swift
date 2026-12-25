import Foundation
import LoomGeometry

public struct LoomMenuSlider: Equatable {
    public let min: Double
    public let max: Double
    public let value: Double
    public let mid: Double?
    public let icon: String
    public let iconOff: String
    public let onChange: String?

    public init(min: Double, max: Double, value: Double, mid: Double? = nil, icon: String = "", iconOff: String = "", onChange: String? = nil) {
        (self.min, self.max, self.value, self.mid, self.icon, self.iconOff, self.onChange) = (min, max, value, mid, icon, iconOff, onChange)
    }

    public var isSpeed: Bool { icon == "menu_speed" }
    public var middle: Double { mid ?? (min + (max - min) / 2) }

    public static func parse(_ value: Value) -> LoomMenuSlider? {
        guard case let .record(fields) = value else { return nil }
        let low = fields["min"]?.asFiniteDouble ?? 0, high = fields["max"]?.asFiniteDouble ?? 1
        guard high > low else { return nil }
        let current = Swift.min(high, Swift.max(low, fields["value"]?.asFiniteDouble ?? low))
        let mid = fields["mid"]?.asFiniteDouble.map { Swift.min(high, Swift.max(low, $0)) }
        let icon = fields["icon"]?.text ?? ""
        let off = fields["iconOff"]?.text ?? fields["mutedIcon"]?.text ?? ""
        let onChange = fields["onChange"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
        return LoomMenuSlider(min: low, max: high, value: current, mid: mid, icon: icon, iconOff: off.isEmpty ? icon : off, onChange: onChange)
    }

    public func clamped(_ v: Double) -> Double { Swift.min(max, Swift.max(min, v)) }

    public func snapped(_ raw: Double) -> Double {
        var v = clamped(raw)
        let m = middle
        if abs(v - m) < 0.08 { v = m }
        if v <= min + 0.08 { v = min }
        if v >= max - 0.08 { v = max }
        return clamped(v)
    }

    public func fraction(_ v: Double) -> Double { (clamped(v) - min) / (max - min) }
    public func spoken(_ v: Double) -> String { isSpeed ? Self.formatTenths(v, suffix: "x") : Value.double((v * 100).rounded()).text + "%" }
    public func stepped(from current: Double, increment: Bool) -> Double { clamped(current + (increment ? 1 : -1) * (max - min) / 20) }

    public func track(in rowFrame: CGRect, inset: Double, side: Double, rightToLeft: Bool) -> CGRect {
        let leading = isSpeed ? inset + side + 28 : inset + 38
        let trailing = isSpeed ? inset + side + 44 : inset + 11
        let width = Swift.max(1, Double(rowFrame.width) - leading - trailing)
        let x = Double(LoomMenuPlacement.horizontal(CGFloat(leading), width: CGFloat(width), in: rowFrame, rightToLeft: rightToLeft))
        return CGRect(x: x, y: Double(rowFrame.minY), width: width, height: Double(rowFrame.height))
    }

    public func value(at x: CGFloat, in track: CGRect, rightToLeft: Bool) -> Double {
        let raw = Double((x - track.minX) / track.width)
        let frac = Swift.min(1, Swift.max(0, rightToLeft ? 1 - raw : raw))
        return snapped(min + frac * (max - min))
    }

    public static func presetMatches(_ preset: Double, live: Double) -> Bool { (live * 10).rounded() == (preset * 10).rounded() }

    public static func formatTenths(_ v: Double, suffix: String) -> String {
        let tenths = Int(Swift.max(-1e9, Swift.min(1e9, v * 10)).rounded()), sign = tenths < 0 ? "-" : "", mag = abs(tenths)
        return "\(sign)\(mag / 10).\(mag % 10)\(suffix)"
    }
}

public struct LoomMenuTile: Equatable {
    public enum Kind: Equatable { case media, image, icon }

    public let id: Value
    public let label: String
    public let source: String
    public let kind: Kind
    public let size: Double

    public init(id: Value, label: String, source: String, kind: Kind, size: Double) {
        (self.id, self.label, self.source, self.kind, self.size) = (id, label, source, kind, size)
    }

    public var cell: Double { size + 8 }

    public static func parseStrip(_ value: Value?) -> [LoomMenuTile] {
        guard let list = value?.asList else { return [] }
        let sources: [(String, Kind)] = [("media", .media), ("image", .image), ("icon", .icon)]
        return list.compactMap { entry in
            guard case let .record(fields) = entry else { return nil }
            let id = fields["id"] ?? .null
            let found = sources.compactMap { key, kind -> (Kind, String)? in
                guard let text = fields[key]?.text, !text.isEmpty else { return nil }
                return (kind, text)
            }.first ?? (.media, "")
            guard id != .null || !found.1.isEmpty else { return nil }
            let size = fields["size"]?.asFiniteDouble.flatMap { $0 > 0 ? $0 : nil } ?? 26
            return LoomMenuTile(id: id, label: fields["label"]?.text ?? "", source: found.1, kind: found.0, size: size)
        }
    }

    public static func stripSize(of tiles: [LoomMenuTile]) -> CGSize {
        let width = 12 + tiles.reduce(0) { $0 + $1.cell } + Double(Swift.max(0, tiles.count - 1)) * 2
        let height = tiles.reduce(0) { Swift.max($0, $1.cell) } + 2
        return CGSize(width: width, height: height)
    }

    public static func rects(for tiles: [LoomMenuTile], in rowFrame: CGRect, rightToLeft: Bool) -> [CGRect] {
        guard !tiles.isEmpty else { return [] }
        var cursor = 6.0
        return tiles.map { tile in
            let side = tile.cell
            let x = Double(LoomMenuPlacement.horizontal(CGFloat(cursor), width: CGFloat(side), in: rowFrame, rightToLeft: rightToLeft))
            cursor += side + 2
            return CGRect(x: x, y: Double(rowFrame.midY) - side / 2, width: side, height: side)
        }
    }

    public static func hit(at point: CGPoint, in tiles: [LoomMenuTile], rowFrame: CGRect, rightToLeft: Bool) -> Int? {
        guard rowFrame.contains(point) else { return nil }
        return rects(for: tiles, in: rowFrame, rightToLeft: rightToLeft).firstIndex { $0.contains(point) }
    }
}

public struct LoomMenuAnchorPlacement: Equatable {
    public let trailingAnchor: String
    public let anchorX: Double
    public let anchorY: Double

    public init(trailingAnchor: String, anchorX: Double, anchorY: Double) {
        (self.trailingAnchor, self.anchorX, self.anchorY) = (trailingAnchor, anchorX, anchorY)
    }

    public static func parse(_ fields: [String: Value]) -> LoomMenuAnchorPlacement? {
        guard let id = fields["trailingAnchor"]?.asString, !id.isEmpty else { return nil }
        return LoomMenuAnchorPlacement(trailingAnchor: id, anchorX: fields["anchorX"]?.asFiniteDouble ?? 0, anchorY: fields["anchorY"]?.asFiniteDouble ?? 0)
    }
}
