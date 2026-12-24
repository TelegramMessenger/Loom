import Foundation

struct GLTFDraco {
    static let damaged = GLTFError.malformed("Draco data is damaged")
    static let mismatch = GLTFError.malformed("Draco data doesn't match its accessors")

    struct Attribute {
        enum Values {
            case integers([Int32])
            case floats([Float])
        }

        let id: Int
        let components: Int
        let isUnsigned: Bool
        var values: Values
        var entries: [Int32]
    }

    private struct Description {
        let id: Int
        let type: Int
        let dataType: Int
        let components: Int
        var coder = 0
    }

    private enum Kind: Int {
        case raw = 0, integers, quantized, normals
    }

    private(set) var indices: [Int32] = []
    private(set) var attributes: [Attribute] = []
    private var positions: GLTFDracoPositions?

    init(_ bytes: [UInt8], faces: Int, points: Int, maxValues: Int) throws {
        var reader = GLTFDracoReader(bytes)
        guard try reader.bytes(5) == Array("DRACO".utf8) else { throw Self.damaged }
        let version = (try reader.byte(), try reader.byte())
        guard version == (2, 2) else { throw GLTFError.unsupported("Draco bitstream \(version.0).\(version.1) is not supported") }
        guard try reader.byte() == 1 else { throw GLTFError.unsupported("Draco point clouds are not supported") }
        let method = try reader.byte()
        if try reader.number(2) & 0x8000 != 0 { try reader.skipMetadata() }
        guard faces > 0, points > 0 else { throw Self.mismatch }
        var left = maxValues
        switch method {
        case 0:
            indices = try Self.sequentialIndices(&reader, faces: faces, points: points)
            let count = try reader.byte()
            let groups = try (0..<count).map { _ in try Self.descriptions(&reader) }
            for group in groups { try read(group, &reader, entries: points, surface: nil, &left) }
            let same = (0..<Int32(points)).map { $0 }
            for index in attributes.indices { attributes[index].entries = same }
        case 1:
            var connectivity = try GLTFDracoEdgebreaker(&reader, faces: faces, maxValues: maxValues)
            let count = try reader.byte()
            let layouts = try (0..<count).map { _ in (table: Int(Int8(truncatingIfNeeded: try reader.byte())), kind: try reader.byte(), order: try reader.byte()) }
            let groups = try (0..<count).map { _ in try Self.descriptions(&reader) }
            let tables = connectivity.attributeTables()
            let (cornerPoints, total) = connectivity.points(tables)
            guard total == points else { throw Self.mismatch }
            indices = cornerPoints
            for (layout, group) in zip(layouts, groups) {
                guard layout.table < tables.count, layout.kind < 2, layout.order < 2 else { throw Self.damaged }
                let table = layout.table < 0 || layout.kind == 0 ? connectivity.corners : tables[layout.table]
                let surface = GLTFDracoSurface(table: table, sequence: GLTFDracoTraversal.sequence(over: table, byDegree: layout.order == 1))
                let first = attributes.count
                try read(group, &reader, entries: surface.sequence.corners.count, surface: surface, &left)
                var entries = Array(repeating: Int32(0), count: points)
                for corner in cornerPoints.indices { entries[Int(cornerPoints[corner])] = Int32(surface.entry(corner)) }
                for index in first..<attributes.count { attributes[index].entries = entries }
            }
        default:
            throw Self.damaged
        }
    }

    private static func sequentialIndices(_ reader: inout GLTFDracoReader, faces: Int, points: Int) throws -> [Int32] {
        guard try reader.count() == faces, try reader.count() == points else { throw mismatch }
        var indices: [Int32] = []
        indices.reserveCapacity(faces * 3)
        switch try reader.byte() {
        case 0:
            var last = 0
            for symbol in try reader.symbols(faces * 3, components: 1) {
                last += symbol & 1 == 0 ? Int(symbol >> 1) : -Int(symbol >> 1)
                guard last >= 0, last < points else { throw damaged }
                indices.append(Int32(last))
            }
        case 1:
            for _ in 0..<faces * 3 {
                let index = points < 1 << 8 ? try reader.byte() : points < 1 << 16 ? Int(try reader.number(2)) : points < 1 << 21 ? try reader.count() : Int(try reader.number(4))
                guard index < points else { throw damaged }
                indices.append(Int32(index))
            }
        default:
            throw damaged
        }
        return indices
    }

    private static func descriptions(_ reader: inout GLTFDracoReader) throws -> [Description] {
        let count = try reader.count()
        guard (1...64).contains(count) else { throw damaged }
        var list: [Description] = []
        for _ in 0..<count {
            let type = try reader.byte(), dataType = try reader.byte(), components = try reader.byte()
            _ = try reader.byte()
            guard (1...16).contains(components) else { throw damaged }
            guard (1...6).contains(dataType) || dataType == 9 else { throw GLTFError.unsupported("Draco attribute data type \(dataType) is not supported") }
            list.append(Description(id: try reader.count(), type: type, dataType: dataType, components: components))
        }
        for index in list.indices { list[index].coder = try reader.byte() }
        return list
    }

    private mutating func read(_ group: [Description], _ reader: inout GLTFDracoReader, entries: Int, surface: GLTFDracoSurface?, _ left: inout Int) throws {
        var portable: [(kind: Kind, values: [Int32])] = []
        let first = attributes.count
        for item in group {
            guard let kind = Kind(rawValue: item.coder), kind != .normals || item.components == 3 else { throw Self.damaged }
            let components = kind == .normals ? 2 : item.components, count = entries * components
            guard count <= left else { throw GLTFError.limitExceeded("Draco attributes exceed the read budget") }
            left -= count
            var attribute = Attribute(id: item.id, components: item.components, isUnsigned: item.dataType % 2 == 0, values: .integers([]), entries: [])
            if kind == .raw {
                attribute.values = try Self.rawValues(&reader, item, count: count)
                portable.append((kind, []))
            } else {
                let values = try integers(&reader, count: count, components: components, surface: surface)
                if item.type == 0, item.components == 3, kind != .normals, positions == nil, let surface { positions = GLTFDracoPositions(surface: surface, values: values) }
                portable.append((kind, values))
            }
            attributes.append(attribute)
        }
        for index in portable.indices {
            let item = portable[index], components = group[index].components
            portable[index].values = []
            switch item.kind {
            case .raw: break
            case .integers: attributes[first + index].values = .integers(item.values)
            case .quantized:
                let low = try (0..<components).map { _ in try reader.float() }, range = try reader.float(), bits = try reader.byte()
                guard (1...30).contains(bits) else { throw Self.damaged }
                let step = range / Float(1 << bits - 1)
                var values = Array(repeating: Float(0), count: item.values.count)
                for slot in values.indices { values[slot] = Float(item.values[slot]) * step + low[slot % components] }
                attributes[first + index].values = .floats(values)
            case .normals:
                let octahedron = try GLTFDracoOctahedron(bits: try reader.byte())
                var values: [Float] = []
                values.reserveCapacity(entries * 3)
                for entry in 0..<entries {
                    let normal = octahedron.normal((Int(item.values[entry * 2]), Int(item.values[entry * 2 + 1])))
                    values += [normal.0, normal.1, normal.2]
                }
                attributes[first + index].values = .floats(values)
            }
        }
    }

    private static func rawValues(_ reader: inout GLTFDracoReader, _ item: Description, count: Int) throws -> Attribute.Values {
        if item.dataType == 9 { return .floats(try (0..<count).map { _ in try reader.float() }) }
        let size = [1, 1, 2, 2, 4, 4][item.dataType - 1]
        return .integers(try (0..<count).map { _ in
            let value = try reader.number(size)
            return item.dataType == 1 ? Int32(Int8(truncatingIfNeeded: value)) : item.dataType == 3 ? Int32(Int16(truncatingIfNeeded: value)) : Int32(bitPattern: value)
        })
    }

    private func integers(_ reader: inout GLTFDracoReader, count: Int, components: Int, surface: GLTFDracoSurface?) throws -> [Int32] {
        let scheme = Int8(truncatingIfNeeded: try reader.byte())
        let transform = scheme == -2 ? 0 : try reader.byte()
        let symbols: [UInt32]
        if try reader.byte() > 0 {
            symbols = try reader.symbols(count, components: components)
        } else {
            let size = try reader.byte()
            guard (1...4).contains(size) else { throw Self.damaged }
            symbols = try (0..<count).map { _ in try reader.number(size) }
        }
        var values = symbols.map { transform == 3 ? Int32(bitPattern: $0) : Int32(bitPattern: $0 >> 1) ^ -Int32($0 & 1) }
        guard transform == 0 || transform == 1 || transform == 3 && components == 2 else {
            throw GLTFError.unsupported("Draco prediction transform \(transform) is not supported")
        }
        switch (scheme, transform) {
        case (-2, _):
            break
        case (0, 1):
            let wrap = try GLTFDracoWrap(&reader)
            for index in values.indices { values[index] = wrap.value(index < components ? 0 : values[index - components], values[index]) }
        case (0, 3):
            let octahedron = try GLTFDracoOctahedron(&reader)
            var last = (s: 0, t: 0)
            for index in stride(from: 0, to: values.count, by: 2) {
                last = octahedron.value(last, (Int(values[index]), Int(values[index + 1])))
                last = (Int(Int32(truncatingIfNeeded: last.s)), Int(Int32(truncatingIfNeeded: last.t)))
                (values[index], values[index + 1]) = (Int32(last.s), Int32(last.t))
            }
        case (1, 1), (4, 1), (5, 1), (6, 3):
            guard let surface else { throw Self.damaged }
            let predictor = GLTFDracoPredictor(surface: surface, components: components)
            switch scheme {
            case 1: predictor.parallelogram(&values, try GLTFDracoWrap(&reader))
            case 4: try predictor.constrained(&values, &reader)
            default:
                guard let positions else { throw Self.damaged }
                if scheme == 5 {
                    try predictor.textureCoordinates(&values, &reader, positions: positions)
                } else {
                    try predictor.normals(&values, &reader, positions: positions)
                }
            }
        default:
            throw GLTFError.unsupported("Draco prediction \(scheme) is not supported")
        }
        return values
    }
}

extension GLTFDracoReader {
    mutating func bytes(_ count: Int) throws -> [UInt8] { Array(bytes[try block(count)]) }

    mutating func skipMetadata() throws {
        for _ in 0..<(try count()) {
            _ = try count()
            try skipMetadataElement(depth: 0)
        }
        try skipMetadataElement(depth: 0)
    }

    private mutating func skipMetadataElement(depth: Int) throws {
        guard depth < 32 else { throw GLTFError.limitExceeded("Draco metadata is nested too deeply") }
        for _ in 0..<(try count()) {
            let name = try byte()
            _ = try block(name)
            let value = try count()
            _ = try block(value)
        }
        for _ in 0..<(try count()) {
            let size = try byte()
            _ = try block(size)
            try skipMetadataElement(depth: depth + 1)
        }
    }
}

extension GLTFDraco {
    var valueCount: Int { attributes.reduce(0) { $0 + $1.components * $1.entries.count } }

    func indexData(as accessor: GLTFAccessor) throws -> Data {
        guard accessor.element == .scalar, accessor.count == indices.count else { throw Self.mismatch }
        return try Self.data(indices.lazy.map { Int($0) }, as: accessor.component)
    }

    func data(of id: Int, as accessor: GLTFAccessor) throws -> Data {
        guard let attribute = attributes.first(where: { $0.id == id }), attribute.components == accessor.element.components,
              attribute.entries.count == accessor.count else { throw Self.mismatch }
        let components = attribute.components
        switch attribute.values {
        case let .floats(values):
            guard accessor.component == .float else { throw Self.mismatch }
            return Self.floats(attribute.entries.lazy.flatMap { entry in (0..<components).lazy.map { values[Int(entry) * components + $0] } })
        case let .integers(values):
            let numbers = attribute.entries.lazy.flatMap { entry in
                (0..<components).lazy.map { index -> Int in
                    let value = values[Int(entry) * components + index]
                    return attribute.isUnsigned ? Int(UInt32(bitPattern: value)) : Int(value)
                }
            }
            return accessor.component == .float ? Self.floats(numbers.map { Float($0) }) : try Self.data(numbers, as: accessor.component)
        }
    }

    private static func floats(_ values: some Sequence<Float>) -> Data {
        var bytes: [UInt8] = []
        for value in values { append(value.bitPattern, 4, to: &bytes) }
        return Data(bytes)
    }

    private static func data(_ values: some Sequence<Int>, as component: GLTFComponent) throws -> Data {
        let range: ClosedRange<Int>
        switch component {
        case .byte: range = -128...127
        case .ubyte: range = 0...255
        case .short: range = -32768...32767
        case .ushort: range = 0...65535
        case .uint: range = 0...4_294_967_295
        case .float: throw mismatch
        }
        var bytes: [UInt8] = []
        for value in values {
            guard range.contains(value) else { throw mismatch }
            append(UInt32(truncatingIfNeeded: value), component.size, to: &bytes)
        }
        return Data(bytes)
    }

    private static func append(_ value: UInt32, _ size: Int, to bytes: inout [UInt8]) {
        for index in 0..<size { bytes.append(UInt8(truncatingIfNeeded: value >> UInt32(8 * index))) }
    }
}
