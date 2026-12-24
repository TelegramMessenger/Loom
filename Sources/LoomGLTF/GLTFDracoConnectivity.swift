struct GLTFDracoCorners {
    var vertices: [Int32] = []
    var opposites: [Int32] = []
    var first: [Int32] = []

    @inline(__always)
    static func next(_ corner: Int) -> Int { corner < 0 ? corner : corner % 3 == 2 ? corner - 2 : corner + 1 }

    @inline(__always)
    static func previous(_ corner: Int) -> Int { corner < 0 ? corner : corner % 3 == 0 ? corner + 2 : corner - 1 }

    @inline(__always)
    func opposite(_ corner: Int) -> Int { corner < 0 ? corner : Int(opposites[corner]) }

    @inline(__always)
    func vertex(_ corner: Int) -> Int { Int(vertices[corner]) }

    @inline(__always)
    func left(_ corner: Int) -> Int { Self.next(opposite(Self.next(corner))) }

    @inline(__always)
    func right(_ corner: Int) -> Int { Self.previous(opposite(Self.previous(corner))) }

    func isOpen(_ vertex: Int) -> Bool { first[vertex] < 0 || left(Int(first[vertex])) < 0 }

    func check() throws {
        var reached = 0
        for (vertex, start) in first.enumerated() where start >= 0 {
            var corner = Int(start)
            repeat {
                guard vertices[corner] == Int32(vertex) else { throw GLTFDraco.damaged }
                reached += 1
                corner = right(corner)
            } while corner >= 0 && corner != Int(start)
        }
        guard reached == vertices.count else { throw GLTFDraco.damaged }
    }

    func split(along seams: [Bool]) -> GLTFDracoCorners {
        var table = GLTFDracoCorners(vertices: vertices, opposites: opposites, first: [])
        for corner in seams.indices where seams[corner] { table.opposites[corner] = -1 }
        table.first.reserveCapacity(first.count)
        for start in first where start >= 0 {
            var edge = Int(start), next = table.left(edge)
            while next >= 0, next != Int(start) {
                edge = next
                next = table.left(edge)
            }
            if next >= 0 { edge = Int(start) }
            var corner = edge
            repeat {
                if corner == edge || seams[Self.next(corner)] { table.first.append(Int32(corner)) }
                table.vertices[corner] = Int32(table.first.count - 1)
                corner = right(corner)
            } while corner >= 0 && corner != edge
        }
        return table
    }

    mutating func join(_ a: Int, _ b: Int) throws {
        guard a != b, opposites[a] < 0, opposites[b] < 0 else { throw GLTFDraco.damaged }
        opposites[a] = Int32(b)
        opposites[b] = Int32(a)
    }

    mutating func place(_ corner: Int, _ vertex: Int) {
        vertices[corner] = Int32(vertex)
        if left(corner) < 0 { first[vertex] = Int32(corner) }
    }
}

struct GLTFDracoEdgebreaker {
    private enum Step: UInt32 {
        case close = 0, split = 1, left = 3, right = 5, end = 7
    }

    private struct Split {
        let source: Int
        let target: Int
        var isRight = false
    }

    private static let steps: [Step] = [.close, .split, .left, .right, .end]

    private(set) var corners = GLTFDracoCorners()
    private(set) var seams: [GLTFDracoFlags] = []
    private(set) var isHole: [Bool] = []
    private var active: [Int] = []
    private var lastVertex = -1
    private var work: Int
    private var isolated: [Int] = []

    init(_ reader: inout GLTFDracoReader, faces expected: Int, maxValues: Int) throws {
        let kind = try reader.byte()
        guard kind == 0 || kind == 2 else { throw GLTFError.unsupported("Draco connectivity \(kind) is not supported") }
        let vertexCount = try reader.count()
        let faces = try reader.count()
        guard faces == expected else { throw GLTFDraco.mismatch }
        let tables = try reader.byte()
        guard tables * faces * 3 <= maxValues else { throw GLTFError.limitExceeded("Draco seams exceed the read budget") }
        let steps = try reader.count(), splitSteps = try reader.count()
        guard steps <= faces, splitSteps <= steps, vertexCount <= faces * 3 else { throw GLTFDraco.damaged }
        let capacity = vertexCount + splitSteps
        work = 256 * faces + 4096
        corners.vertices = Array(repeating: -1, count: faces * 3)
        corners.opposites = corners.vertices
        corners.first = Array(repeating: -1, count: capacity)
        isHole = Array(repeating: true, count: capacity)
        var splits = try Self.splits(&reader, steps: steps)

        var symbols: GLTFDracoReader?
        if kind == 0 {
            let size = try reader.count()
            symbols = GLTFDracoReader(reader.bytes, try reader.block(size))
        }
        var starts = try GLTFDracoFlags(&reader)
        for _ in 0..<tables { seams.append(try GLTFDracoFlags(&reader)) }
        var contexts: [[UInt32]] = []
        var valences: [Int32] = []
        if kind == 2 {
            valences = Array(repeating: 0, count: capacity)
            var left = steps
            for _ in 0..<6 {
                let count = try reader.count()
                guard count <= left else { throw GLTFDraco.damaged }
                left -= count
                contexts.append(try reader.symbols(count, components: 1))
            }
        }

        var parked: [Int: [Int]] = [:]
        var context: Int?
        for index in 0..<steps {
            let step: Step
            if symbols != nil {
                let first = try symbols?.bits(1) ?? 0
                let code = first == 0 ? 0 : try 1 | (symbols?.bits(2) ?? 0) << 1
                guard let known = Step(rawValue: code) else { throw GLTFDraco.damaged }
                step = known
            } else if let context {
                guard let code = contexts[context].popLast(), code < 5 else { throw GLTFDraco.damaged }
                step = Self.steps[Int(code)]
            } else {
                step = .end
            }
            let corner = index * 3
            let merged = try add(step, corner: corner, parked: parked.removeValue(forKey: index))
            if kind == 2 {
                let tip = corners.vertex(corner), next = corners.vertex(corner + 1), previous = corners.vertex(corner + 2)
                if let merged { valences[tip] += valences[merged] }
                valences[tip] += step == .close || step == .split ? 0 : step == .end ? 2 : 1
                valences[next] += step == .left || step == .end ? 2 : 1
                valences[previous] += step == .right || step == .end ? 2 : 1
                context = min(max(Int(valences[next]), 2), 7) - 2
            }
            guard step != .close, step != .split else { continue }
            while let split = splits.last, split.source == steps - index - 1 {
                splits.removeLast()
                guard let top = active.last else { throw GLTFDraco.damaged }
                let target = steps - split.target - 1
                guard target > index else { throw GLTFDraco.damaged }
                parked[target, default: []].append(split.isRight ? GLTFDracoCorners.next(top) : GLTFDracoCorners.previous(top))
            }
        }
        guard splits.isEmpty else { throw GLTFDraco.damaged }
        try close(&starts, from: steps, faces: faces)
        if tables == 0 { fillIsolated() }
        try corners.check()
    }

    mutating func attributeTables() -> [GLTFDracoCorners] {
        var edges = seams.map { _ in Array(repeating: false, count: corners.vertices.count) }
        for corner in corners.vertices.indices {
            let opposite = corners.opposite(corner)
            for index in seams.indices where opposite > corner && seams[index].next() {
                edges[index][corner] = true
                edges[index][opposite] = true
            }
        }
        return edges.map(corners.split)
    }

    func points(_ tables: [GLTFDracoCorners]) -> (corners: [Int32], count: Int) {
        guard !tables.isEmpty else { return (corners.vertices, corners.first.reduce(0) { $1 < 0 ? $0 : $0 + 1 }) }
        var points = Array(repeating: Int32(0), count: corners.vertices.count), count = 0
        for vertex in corners.first.indices where corners.first[vertex] >= 0 {
            var start = Int(corners.first[vertex])
            if !isHole[vertex] {
                search: for table in tables {
                    var corner = corners.right(start)
                    while corner >= 0, corner != start {
                        if table.vertices[corner] != table.vertices[start] {
                            start = corner
                            break search
                        }
                        corner = corners.right(corner)
                    }
                }
            }
            var corner = start, previous = start
            repeat {
                if corner == start || tables.contains(where: { $0.vertices[corner] != $0.vertices[previous] }) { count += 1 }
                points[corner] = Int32(count - 1)
                previous = corner
                corner = corners.right(corner)
            } while corner >= 0 && corner != start
        }
        return (points, count)
    }

    private static func splits(_ reader: inout GLTFDracoReader, steps: Int) throws -> [Split] {
        let count = try reader.count()
        guard count <= steps else { throw GLTFDraco.damaged }
        var splits: [Split] = []
        var last = 0
        for _ in 0..<count {
            last += try reader.count()
            let distance = try reader.count()
            guard distance <= last, last < steps else { throw GLTFDraco.damaged }
            splits.append(Split(source: last, target: last - distance))
        }
        for index in splits.indices { splits[index].isRight = try reader.bits(1) == 1 }
        reader.align()
        return splits
    }

    private mutating func spend() throws {
        work -= 1
        guard work > 0 else { throw GLTFError.limitExceeded("Draco connectivity is too complex") }
    }

    private func top() throws -> Int {
        guard let corner = active.last else { throw GLTFDraco.damaged }
        return corner
    }

    private mutating func newVertex() throws -> Int {
        guard lastVertex + 1 < corners.first.count else { throw GLTFDraco.damaged }
        lastVertex += 1
        return lastVertex
    }

    private mutating func lastBefore(_ corner: Int) throws -> Int {
        var found = GLTFDracoCorners.previous(corner)
        while corners.opposite(found) >= 0 {
            try spend()
            found = GLTFDracoCorners.previous(corners.opposite(found))
        }
        return found
    }

    private mutating func lastAfter(_ corner: Int) throws -> Int {
        var found = GLTFDracoCorners.next(corner)
        while corners.opposite(found) >= 0 {
            try spend()
            found = GLTFDracoCorners.next(corners.opposite(found))
        }
        return found
    }

    private mutating func add(_ step: Step, corner: Int, parked: [Int]?) throws -> Int? {
        var merged: Int?
        let tip: Int, next: Int, previous: Int
        switch step {
        case .close:
            let a = try top(), b = try lastBefore(a)
            guard a != b else { throw GLTFDraco.damaged }
            try corners.join(a, corner + 1)
            try corners.join(b, corner + 2)
            tip = corners.vertex(GLTFDracoCorners.next(a))
            next = corners.vertex(GLTFDracoCorners.next(b))
            previous = corners.vertex(GLTFDracoCorners.previous(a))
            isHole[tip] = false
        case .split:
            let b = try top()
            active.removeLast()
            active += parked ?? []
            let a = try top()
            guard a != b else { throw GLTFDraco.damaged }
            try corners.join(a, corner + 2)
            try corners.join(b, corner + 1)
            tip = corners.vertex(GLTFDracoCorners.previous(a))
            next = corners.vertex(GLTFDracoCorners.next(a))
            previous = corners.vertex(GLTFDracoCorners.previous(b))
            let lost = corners.vertex(GLTFDracoCorners.next(b))
            guard lost != tip else { throw GLTFDraco.damaged }
            merged = lost
        case .right:
            let a = try top()
            try corners.join(corner + 2, a)
            tip = corners.vertex(GLTFDracoCorners.previous(a))
            next = corners.vertex(GLTFDracoCorners.next(a))
            previous = try newVertex()
        case .left:
            let a = try top()
            try corners.join(corner + 1, a)
            tip = corners.vertex(GLTFDracoCorners.next(a))
            next = try newVertex()
            previous = corners.vertex(GLTFDracoCorners.previous(a))
        case .end:
            tip = try newVertex()
            next = try newVertex()
            previous = try newVertex()
            active.append(corner)
        }
        corners.place(corner, tip)
        corners.place(corner + 1, next)
        corners.place(corner + 2, previous)
        if step != .end { active[active.count - 1] = corner }
        if let merged {
            var turned = GLTFDracoCorners.next(corners.opposite(corner + 1))
            while turned >= 0 {
                try spend()
                corners.place(turned, tip)
                turned = corners.left(turned)
            }
            corners.first[merged] = -1
            isolated.append(merged)
        }
        return merged
    }

    private mutating func close(_ starts: inout GLTFDracoFlags, from steps: Int, faces: Int) throws {
        var face = steps
        while let a = active.popLast() {
            guard starts.next() else { continue }
            guard face < faces else { throw GLTFDraco.damaged }
            let b = try lastBefore(a), c = try lastAfter(a), corner = face * 3
            try corners.join(corner, a)
            try corners.join(corner + 1, b)
            try corners.join(corner + 2, c)
            for (index, side) in [b, c, a].enumerated() {
                let vertex = corners.vertex(GLTFDracoCorners.next(side))
                corners.place(corner + index, vertex)
                isHole[vertex] = false
            }
            face += 1
        }
        guard face == faces else { throw GLTFDraco.damaged }
    }

    private mutating func fillIsolated() {
        guard !isolated.isEmpty else { return }
        var count = corners.first.count
        var places = corners.first.indices.map(Int32.init), owners = places
        for empty in isolated {
            while count > 0, corners.first[count - 1] < 0 { count -= 1 }
            guard empty < count - 1 else { continue }
            count -= 1
            owners[empty] = owners[count]
            places[Int(owners[count])] = Int32(empty)
            corners.first[empty] = corners.first[count]
            corners.first[count] = -1
            isHole.swapAt(empty, count)
        }
        for corner in corners.vertices.indices { corners.vertices[corner] = places[Int(corners.vertices[corner])] }
    }
}
