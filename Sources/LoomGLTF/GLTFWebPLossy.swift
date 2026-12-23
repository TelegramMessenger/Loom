private struct BoolReader {
    private let bytes: [UInt8]
    private let end: Int
    private var cursor: Int
    private var value: UInt64 = 0
    private var range: UInt64 = 254
    private var bits = -8
    private(set) var isOverrun = false

    init(_ bytes: [UInt8], _ chunk: Range<Int>) {
        self.bytes = bytes
        cursor = chunk.lowerBound
        end = chunk.upperBound
    }

    private mutating func fill() {
        if cursor < end {
            for _ in 0..<min(6, end - cursor) {
                value = value << 8 | UInt64(bytes[cursor])
                cursor += 1
                bits += 8
            }
        } else {
            value <<= 8
            bits += 8
            isOverrun = true
        }
    }

    @inline(__always)
    mutating func bit(_ probability: UInt8) -> Bool {
        if bits < 0 { fill() }
        let split = (range &* UInt64(probability)) >> 8
        let isSet = value >> UInt64(bits) > split
        if isSet {
            value &-= (split &+ 1) << UInt64(bits)
            range &-= split
        } else {
            range = split &+ 1
        }
        let shift = range.leadingZeroBitCount - 56
        range = range << UInt64(shift) &- 1
        bits -= shift
        return isSet
    }

    @inline(__always)
    mutating func one(_ probability: UInt8) -> Int { bit(probability) ? 1 : 0 }

    mutating func number(_ count: Int) -> Int {
        var total = 0
        for _ in 0..<count { total = total << 1 | one(128) }
        return total
    }

    mutating func signed(_ count: Int) -> Int {
        let size = number(count)
        return bit(128) ? -size : size
    }

    mutating func optional(_ count: Int) -> Int { bit(128) ? signed(count) : 0 }
}

private struct Plane {
    var pixels: [UInt8]
    let stride: Int
    let origin: Int

    init(width: Int, height: Int) {
        stride = width + 8
        origin = stride + 1
        pixels = [UInt8](repeating: 127, count: stride * (height + 1))
        for row in 1...height { pixels[row * stride] = 129 }
    }

    mutating func predict(_ start: Int, size: Int, mode: Int, hasTop: Bool, hasLeft: Bool) {
        let corner = Int(pixels[start - stride - 1])
        var level: UInt8 = 128
        if mode == 0, hasTop || hasLeft {
            var sum = 0
            for index in 0..<size {
                if hasTop { sum += Int(pixels[start - stride + index]) }
                if hasLeft { sum += Int(pixels[start + index * stride - 1]) }
            }
            let count = hasTop && hasLeft ? size * 2 : size
            level = UInt8((sum + count / 2) / count)
        }
        for row in 0..<size {
            let line = start + row * stride
            let left = pixels[line - 1]
            for index in 0..<size {
                switch mode {
                case 0: pixels[line + index] = level
                case 1: pixels[line + index] = UInt8(clamping: Int(left) + Int(pixels[start - stride + index]) - corner)
                case 2: pixels[line + index] = pixels[start - stride + index]
                default: pixels[line + index] = left
                }
            }
        }
    }

    mutating func predictBlock(_ start: Int, mode: Int, edge: inout [Int], topRight: Int, topRightStep: Int) {
        for index in 0..<4 {
            edge[4 - index] = Int(pixels[start + index * stride - 1])
            edge[6 + index] = Int(pixels[start - stride + index])
            edge[10 + index] = Int(pixels[topRight + index * topRightStep])
        }
        edge[0] = edge[1]
        edge[5] = Int(pixels[start - stride - 1])
        edge[14] = edge[13]
        let level = (edge[1...4].reduce(4, +) + edge[6...9].reduce(0, +)) >> 3
        for row in 0..<4 {
            for column in 0..<4 {
                let value: Int
                switch mode {
                case 0: value = level
                case 1: value = edge[4 - row] + edge[6 + column] - edge[5]
                case 2: value = Self.three(edge, 6 + column)
                case 3: value = Self.three(edge, 4 - row)
                case 4: value = Self.three(edge, 5 + column - row)
                case 5:
                    let step = column - row / 2
                    value = step < 0 ? Self.three(edge, 6 - row) : (row % 2 == 0 ? Self.two(edge, 5 + step) : Self.three(edge, 5 + step))
                case 6: value = Self.three(edge, 7 + column + row)
                case 7:
                    let place = column + row / 2
                    if column == 3, row > 1 {
                        value = Self.three(edge, 9 + row)
                    } else {
                        value = row % 2 == 0 ? Self.two(edge, 6 + place) : Self.three(edge, 7 + place)
                    }
                case 8:
                    let step = row - column / 2
                    value = step < 0 ? Self.three(edge, 4 + column) : (column % 2 == 0 ? Self.two(edge, 4 - step) : Self.three(edge, 5 - step))
                default:
                    let place = column + row * 2
                    value = place > 5 ? edge[1] : (place % 2 == 0 ? Self.two(edge, 3 - place / 2) : Self.three(edge, 3 - place / 2))
                }
                pixels[start + row * stride + column] = UInt8(clamping: value)
            }
        }
    }

    @inline(__always)
    private static func two(_ edge: [Int], _ index: Int) -> Int { (edge[index] + edge[index + 1] + 1) >> 1 }

    @inline(__always)
    private static func three(_ edge: [Int], _ index: Int) -> Int { (edge[index - 1] + 2 * edge[index] + edge[index + 1] + 2) >> 2 }

    @inline(__always)
    private static func rotate(_ first: Int, _ second: Int, _ third: Int, _ fourth: Int) -> SIMD4<Int> {
        let sum = first &+ third
        let difference = first &- third
        let low = (second &* 35468) >> 16 &- ((fourth &* 20091) >> 16 &+ fourth)
        let high = (second &* 20091) >> 16 &+ second &+ (fourth &* 35468) >> 16
        return SIMD4(sum &+ high, difference &+ low, difference &- low, sum &- high)
    }

    mutating func add(_ values: [Int16], _ offset: Int, at start: Int) {
        let first = Self.rotate(Int(values[offset]), Int(values[offset + 4]), Int(values[offset + 8]), Int(values[offset + 12]))
        let second = Self.rotate(Int(values[offset + 1]), Int(values[offset + 5]), Int(values[offset + 9]), Int(values[offset + 13]))
        let third = Self.rotate(Int(values[offset + 2]), Int(values[offset + 6]), Int(values[offset + 10]), Int(values[offset + 14]))
        let fourth = Self.rotate(Int(values[offset + 3]), Int(values[offset + 7]), Int(values[offset + 11]), Int(values[offset + 15]))
        for row in 0..<4 {
            let line = Self.rotate(first[row] &+ 4, second[row], third[row], fourth[row])
            let target = start + row * stride
            for column in 0..<4 { pixels[target + column] = UInt8(clamping: Int(pixels[target + column]) &+ line[column] >> 3) }
        }
    }

    mutating func filter(_ start: Int, across step: Int, along next: Int, count: Int, limit: Int, inner: Int, sharp: Int, isEdge: Bool) {
        for line in 0..<count {
            let place = start + line * next
            let p1 = Int(pixels[place - 2 * step]), p0 = Int(pixels[place - step])
            let q0 = Int(pixels[place]), q1 = Int(pixels[place + step])
            guard 4 * abs(p0 - q0) + abs(p1 - q1) <= 2 * limit + 1 else { continue }
            var p2 = 0
            var q2 = 0
            if inner > 0 {
                p2 = Int(pixels[place - 3 * step])
                q2 = Int(pixels[place + 2 * step])
                guard abs(p2 - p1) <= inner, abs(p1 - p0) <= inner, abs(q2 - q1) <= inner, abs(q1 - q0) <= inner,
                      abs(Int(pixels[place - 4 * step]) - p2) <= inner, abs(Int(pixels[place + 3 * step]) - q2) <= inner else { continue }
            }
            let isSharp = inner == 0 || abs(p1 - p0) > sharp || abs(q1 - q0) > sharp
            let change = 3 * (q0 - p0) + (isSharp || isEdge ? Self.limited(p1 - q1) : 0)
            if isSharp || !isEdge {
                let after = Self.limited(change + 4) >> 3
                let before = Self.limited(change + 3) >> 3
                pixels[place - step] = UInt8(clamping: p0 + before)
                pixels[place] = UInt8(clamping: q0 - after)
                if !isSharp {
                    let outer = (after + 1) >> 1
                    pixels[place - 2 * step] = UInt8(clamping: p1 + outer)
                    pixels[place + step] = UInt8(clamping: q1 - outer)
                }
            } else {
                let base = Self.limited(change)
                let near = (27 * base + 63) >> 7
                let middle = (18 * base + 63) >> 7
                let far = (9 * base + 63) >> 7
                pixels[place - 3 * step] = UInt8(clamping: p2 + far)
                pixels[place - 2 * step] = UInt8(clamping: p1 + middle)
                pixels[place - step] = UInt8(clamping: p0 + near)
                pixels[place] = UInt8(clamping: q0 - near)
                pixels[place + step] = UInt8(clamping: q1 - middle)
                pixels[place + 2 * step] = UInt8(clamping: q2 - far)
            }
        }
    }

    @inline(__always)
    private static func limited(_ value: Int) -> Int { min(127, max(-128, value)) }
}

struct GLTFWebPLossy {
    private struct Steps {
        var luma = (dc: 0, ac: 0)
        var average = (dc: 0, ac: 0)
        var chroma = (dc: 0, ac: 0)
    }

    private struct Strength {
        var limit = 0
        var inner = 0
        var sharp = 0
    }

    private static let bands = [0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 0]
    private static let zigzag = [0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15]
    private static let largeBits: [[UInt8]] = [[173, 148, 140], [176, 155, 140, 135], [180, 157, 141, 134, 130],
                                               [254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129]]

    let width: Int
    let height: Int
    private let columns: Int
    private let rows: Int
    private var header: BoolReader
    private var tokens: [BoolReader] = []
    private var steps: [Steps] = []
    private var strengths: [Strength] = []
    private var isSimpleFilter = false
    private var segmentOdds: [UInt8]?
    private var skipOdds: UInt8?
    private var odds = GLTFWebPTables.coefficients
    private var luma = Plane(width: 0, height: 1)
    private var blue = Plane(width: 0, height: 1)
    private var red = Plane(width: 0, height: 1)
    private var values = [Int16](repeating: 0, count: 400)
    private var edge = [Int](repeating: 0, count: 15)

    init?(_ bytes: [UInt8], _ chunk: Range<Int>, maxSourcePixels: Int) {
        let start = chunk.lowerBound
        guard chunk.count >= 10 else { return nil }
        let tag = GLTFWebP.number(bytes, start, 3)
        guard tag & 1 == 0, tag >> 1 & 7 <= 3, tag >> 4 & 1 == 1, GLTFWebP.number(bytes, start + 3, 3) == 0x2A019D else { return nil }
        width = GLTFWebP.number(bytes, start + 6, 2) & 0x3FFF
        height = GLTFWebP.number(bytes, start + 8, 2) & 0x3FFF
        let body = start + 10
        guard width > 0, height > 0, width * height <= maxSourcePixels, tag >> 5 <= chunk.upperBound - body else { return nil }
        columns = (width + 15) / 16
        rows = (height + 15) / 16
        header = BoolReader(bytes, body..<(body + tag >> 5))
        guard readHeader(bytes, (body + tag >> 5)..<chunk.upperBound) else { return nil }
    }

    private mutating func readHeader(_ bytes: [UInt8], _ rest: Range<Int>) -> Bool {
        _ = header.number(2)
        var isAbsolute = false
        var quantizers = [0, 0, 0, 0]
        var levels = [0, 0, 0, 0]
        if header.bit(128) {
            let hasMap = header.bit(128)
            isAbsolute = true
            if header.bit(128) {
                isAbsolute = header.bit(128)
                for index in 0..<4 { quantizers[index] = header.optional(7) }
                for index in 0..<4 { levels[index] = header.optional(6) }
            }
            if hasMap {
                var found: [UInt8] = []
                for _ in 0..<3 { found.append(header.bit(128) ? UInt8(header.number(8)) : 255) }
                segmentOdds = found
            }
        }
        isSimpleFilter = header.bit(128)
        let level = header.number(6)
        let sharpness = header.number(3)
        var keyChange = 0
        var blockChange = 0
        if header.bit(128), header.bit(128) {
            for index in 0..<8 {
                let change = header.optional(6)
                if index == 0 { keyChange = change }
                if index == 4 { blockChange = change }
            }
        }
        let count = 1 << header.number(2)
        var cursor = rest.lowerBound + 3 * (count - 1)
        guard cursor < rest.upperBound else { return false }
        for index in 0..<count {
            var size = rest.upperBound - cursor
            if index < count - 1 { size = min(size, GLTFWebP.number(bytes, rest.lowerBound + index * 3, 3)) }
            tokens.append(BoolReader(bytes, cursor..<(cursor + size)))
            cursor += size
        }
        let base = header.number(7)
        let changes = (0..<5).map { _ in header.optional(4) }
        for index in 0..<4 {
            let quantizer = isAbsolute ? quantizers[index] : base + quantizers[index]
            func dc(_ change: Int, _ top: Int = 127) -> Int { GLTFWebPTables.dcSteps[min(top, max(0, quantizer + change))] }
            func ac(_ change: Int) -> Int { GLTFWebPTables.acSteps[min(127, max(0, quantizer + change))] }
            steps.append(Steps(luma: (dc(changes[0]), ac(0)), average: (dc(changes[1]) * 2, max(8, ac(changes[2]) * 155 / 100)),
                               chroma: (dc(changes[3], 117), ac(changes[4]))))
            for isDetailed in [false, true] {
                let total = min(63, max(0, (isAbsolute ? levels[index] : level + levels[index]) + keyChange + (isDetailed ? blockChange : 0)))
                guard level > 0, total > 0 else {
                    strengths.append(Strength())
                    continue
                }
                var inner = total
                if sharpness > 0 { inner = min(inner >> (sharpness > 4 ? 2 : 1), 9 - sharpness) }
                inner = max(1, inner)
                strengths.append(Strength(limit: 2 * total + inner, inner: inner, sharp: total >= 40 ? 2 : (total >= 15 ? 1 : 0)))
            }
        }
        _ = header.bit(128)
        for index in odds.indices where header.bit(GLTFWebPTables.coefficientUpdates[index]) { odds[index] = UInt8(header.number(8)) }
        if header.bit(128) { skipOdds = UInt8(header.number(8)) }
        return !header.isOverrun
    }

    mutating func decode() -> Bool {
        luma = Plane(width: columns * 16, height: rows * 16)
        blue = Plane(width: columns * 8, height: rows * 8)
        red = blue
        var topModes = [Int](repeating: 0, count: columns * 4)
        var topFilled = [Bool](repeating: false, count: columns * 9)
        var filters: [(strength: Strength, isInner: Bool)] = []
        for row in 0..<rows {
            var leftModes = [0, 0, 0, 0]
            var leftFilled = [Bool](repeating: false, count: 9)
            var reader = tokens[row & (tokens.count - 1)]
            for column in 0..<columns {
                var segment = 0
                if let odds = segmentOdds { segment = header.bit(odds[0]) ? 2 + header.one(odds[2]) : header.one(odds[1]) }
                let isSkipped = skipOdds.map { header.bit($0) } ?? false
                let isDetailed = !header.bit(145)
                var modes = [Int](repeating: 0, count: 16)
                if isDetailed {
                    for index in 0..<16 {
                        let mode = blockMode(topModes[column * 4 + index % 4] * 90 + leftModes[index / 4] * 9)
                        modes[index] = mode
                        topModes[column * 4 + index % 4] = mode
                        leftModes[index / 4] = mode
                    }
                } else {
                    modes[0] = header.bit(156) ? (header.bit(128) ? 1 : 3) : (header.bit(163) ? 2 : 0)
                    for index in 0..<4 {
                        topModes[column * 4 + index] = modes[0]
                        leftModes[index] = modes[0]
                    }
                }
                let chromaMode = !header.bit(142) ? 0 : (!header.bit(114) ? 2 : (header.bit(183) ? 1 : 3))
                guard !header.isOverrun else { return false }
                var filled: UInt32 = 0
                if isSkipped {
                    for index in 0..<(isDetailed ? 8 : 9) {
                        topFilled[column * 9 + index] = false
                        leftFilled[index] = false
                    }
                } else {
                    filled = readValues(&reader, steps[segment], isDetailed: isDetailed, &topFilled, column * 9, &leftFilled)
                    guard !reader.isOverrun else { return false }
                }
                draw(row, column, isDetailed: isDetailed, modes: modes, chromaMode: chromaMode, filled: filled)
                filters.append((strengths[segment * 2 + (isDetailed ? 1 : 0)], isDetailed || filled != 0))
            }
            tokens[row & (tokens.count - 1)] = reader
        }
        for index in filters.indices where filters[index].strength.limit > 0 {
            soften(index / columns, index % columns, filters[index].strength, isInner: filters[index].isInner)
        }
        return true
    }

    private mutating func blockMode(_ start: Int) -> Int {
        func odds(_ index: Int) -> UInt8 { GLTFWebPTables.blockModes[start + index] }
        if !header.bit(odds(0)) { return 0 }
        if !header.bit(odds(1)) { return 1 }
        if !header.bit(odds(2)) { return 2 }
        if !header.bit(odds(3)) {
            if !header.bit(odds(4)) { return 3 }
            return header.bit(odds(5)) ? 5 : 4
        }
        if !header.bit(odds(6)) { return 6 }
        if !header.bit(odds(7)) { return 7 }
        return header.bit(odds(8)) ? 9 : 8
    }

    private mutating func readValues(_ reader: inout BoolReader, _ steps: Steps, isDetailed: Bool, _ top: inout [Bool], _ start: Int, _ left: inout [Bool]) -> UInt32 {
        for index in values.indices { values[index] = 0 }
        var filled: UInt32 = 0
        var kind = 3
        var first = 0
        if !isDetailed {
            let count = readBlock(&reader, kind: 1, context: (top[start + 8] ? 1 : 0) + (left[8] ? 1 : 0), first: 0, steps.average, at: 384)
            top[start + 8] = count > 0
            left[8] = count > 0
            if count > 0 { spreadAverages() }
            kind = 0
            first = 1
        }
        for block in 0..<24 {
            let isLuma = block < 16
            let above = isLuma ? block % 4 : 4 + (block - 16) / 4 * 2 + block % 2
            let beside = isLuma ? block / 4 : 4 + (block - 16) / 4 * 2 + block / 2 % 2
            let context = (top[start + above] ? 1 : 0) + (left[beside] ? 1 : 0)
            let count = readBlock(&reader, kind: isLuma ? kind : 2, context: context, first: isLuma ? first : 0, isLuma ? steps.luma : steps.chroma, at: block * 16)
            let isFilled = count > (isLuma ? first : 0)
            top[start + above] = isFilled
            left[beside] = isFilled
            if count > 1 || values[block * 16] != 0 { filled |= 1 << UInt32(block) }
        }
        return filled
    }

    private mutating func readBlock(_ reader: inout BoolReader, kind: Int, context: Int, first: Int, _ steps: (dc: Int, ac: Int), at start: Int) -> Int {
        var index = first
        var place = ((kind * 8 + Self.bands[index]) * 3 + context) * 11
        while index < 16 {
            if !reader.bit(odds[place]) { return index }
            while !reader.bit(odds[place + 1]) {
                index += 1
                if index == 16 { return 16 }
                place = (kind * 8 + Self.bands[index]) * 33
            }
            let next = (kind * 8 + Self.bands[index + 1]) * 33
            var value = 1
            if reader.bit(odds[place + 2]) {
                value = largeValue(&reader, place)
                place = next + 22
            } else {
                place = next + 11
            }
            if reader.bit(128) { value = -value }
            values[start + Self.zigzag[index]] = Int16(truncatingIfNeeded: value * (index > 0 ? steps.ac : steps.dc))
            index += 1
        }
        return 16
    }

    private func largeValue(_ reader: inout BoolReader, _ place: Int) -> Int {
        if !reader.bit(odds[place + 3]) {
            if !reader.bit(odds[place + 4]) { return 2 }
            return 3 + reader.one(odds[place + 5])
        }
        if !reader.bit(odds[place + 6]) {
            if !reader.bit(odds[place + 7]) { return 5 + reader.one(159) }
            let high = reader.one(165)
            return 7 + 2 * high + reader.one(145)
        }
        let high = reader.one(odds[place + 8])
        let kind = high * 2 + reader.one(odds[place + 9 + high])
        var value = 0
        for probability in Self.largeBits[kind] { value = value << 1 | reader.one(probability) }
        return value + 3 + 8 << kind
    }

    private mutating func spreadAverages() {
        var middle = [Int](repeating: 0, count: 16)
        for index in 0..<4 {
            let first = Int(values[384 + index]), second = Int(values[388 + index])
            let third = Int(values[392 + index]), fourth = Int(values[396 + index])
            middle[index] = first + fourth + second + third
            middle[8 + index] = first + fourth - second - third
            middle[4 + index] = first - fourth + second - third
            middle[12 + index] = first - fourth - second + third
        }
        for row in 0..<4 {
            let base = middle[row * 4] + 3
            let outer = middle[row * 4 + 3]
            let sum = middle[row * 4 + 1] + middle[row * 4 + 2]
            let difference = middle[row * 4 + 1] - middle[row * 4 + 2]
            for (column, value) in [base + outer + sum, base - outer + difference, base + outer - sum, base - outer - difference].enumerated() {
                values[(row * 4 + column) * 16] = Int16(truncatingIfNeeded: value >> 3)
            }
        }
    }

    private mutating func draw(_ row: Int, _ column: Int, isDetailed: Bool, modes: [Int], chromaMode: Int, filled: UInt32) {
        let start = luma.origin + (row * luma.stride + column) * 16
        if !isDetailed { luma.predict(start, size: 16, mode: modes[0], hasTop: row > 0, hasLeft: column > 0) }
        for block in 0..<16 {
            let place = start + block / 4 * 4 * luma.stride + block % 4 * 4
            if isDetailed {
                let isLast = block % 4 == 3 && row > 0 && column == columns - 1
                let topRight = block % 4 == 3 ? start - luma.stride + (isLast ? 15 : 16) : place - luma.stride + 4
                luma.predictBlock(place, mode: modes[block], edge: &edge, topRight: topRight, topRightStep: isLast ? 0 : 1)
            }
            if filled >> UInt32(block) & 1 == 1 { luma.add(values, block * 16, at: place) }
        }
        let chroma = blue.origin + (row * blue.stride + column) * 8
        blue.predict(chroma, size: 8, mode: chromaMode, hasTop: row > 0, hasLeft: column > 0)
        red.predict(chroma, size: 8, mode: chromaMode, hasTop: row > 0, hasLeft: column > 0)
        for block in 0..<4 {
            let place = chroma + block / 2 * 4 * blue.stride + block % 2 * 4
            if filled >> UInt32(16 + block) & 1 == 1 { blue.add(values, (16 + block) * 16, at: place) }
            if filled >> UInt32(20 + block) & 1 == 1 { red.add(values, (20 + block) * 16, at: place) }
        }
    }

    private mutating func soften(_ row: Int, _ column: Int, _ strength: Strength, isInner: Bool) {
        let start = luma.origin + (row * luma.stride + column) * 16
        let chroma = blue.origin + (row * blue.stride + column) * 8
        let inner = isSimpleFilter ? 0 : strength.inner
        for isVertical in [false, true] {
            let step = isVertical ? luma.stride : 1
            let next = isVertical ? 1 : luma.stride
            let chromaStep = isVertical ? blue.stride : 1
            let chromaNext = isVertical ? 1 : blue.stride
            if isVertical ? row > 0 : column > 0 {
                luma.filter(start, across: step, along: next, count: 16, limit: strength.limit + 4, inner: inner, sharp: strength.sharp, isEdge: true)
                if !isSimpleFilter {
                    blue.filter(chroma, across: chromaStep, along: chromaNext, count: 8, limit: strength.limit + 4, inner: inner, sharp: strength.sharp, isEdge: true)
                    red.filter(chroma, across: chromaStep, along: chromaNext, count: 8, limit: strength.limit + 4, inner: inner, sharp: strength.sharp, isEdge: true)
                }
            }
            guard isInner else { continue }
            for offset in 1..<4 {
                luma.filter(start + offset * 4 * step, across: step, along: next, count: 16, limit: strength.limit, inner: inner, sharp: strength.sharp, isEdge: false)
            }
            if !isSimpleFilter {
                blue.filter(chroma + 4 * chromaStep, across: chromaStep, along: chromaNext, count: 8, limit: strength.limit, inner: inner, sharp: strength.sharp, isEdge: false)
                red.filter(chroma + 4 * chromaStep, across: chromaStep, along: chromaNext, count: 8, limit: strength.limit, inner: inner, sharp: strength.sharp, isEdge: false)
            }
        }
    }

    func image(opacity: [UInt8], maxDimension: Int) -> GLTFPNG.Image {
        let lastRow = (height - 1) / 2
        let lastColumn = (width - 1) / 2
        return GLTFPNG.Image.render(width: width, height: height, maxDimension: maxDimension) { row, pixels, start in
            let near = blue.origin + row / 2 * blue.stride
            let far = blue.origin + min(lastRow, max(0, row / 2 + (row % 2 == 0 ? -1 : 1))) * blue.stride
            let line = luma.origin + row * luma.stride
            for column in 0..<width {
                let place = column / 2
                let side = min(lastColumn, max(0, place + (column % 2 == 0 ? -1 : 1)))
                let blueness = Self.blend(blue.pixels[near + place], blue.pixels[near + side], blue.pixels[far + place], blue.pixels[far + side])
                let redness = Self.blend(red.pixels[near + place], red.pixels[near + side], red.pixels[far + place], red.pixels[far + side])
                let light = (Int(luma.pixels[line + column]) &* 19077) >> 8
                GLTFWebP.store(Self.channel(light &+ (redness &* 26149) >> 8 &- 14234),
                               Self.channel(light &- (blueness &* 6419) >> 8 &- (redness &* 13320) >> 8 &+ 8708),
                               Self.channel(light &+ (blueness &* 33050) >> 8 &- 17685),
                               opacity.isEmpty ? 255 : UInt32(opacity[row * width + column]), &pixels, start + column * 4)
            }
        }
    }

    @inline(__always)
    private static func blend(_ near: UInt8, _ side: UInt8, _ far: UInt8, _ corner: UInt8) -> Int {
        let near = Int(near), side = Int(side), far = Int(far), corner = Int(corner)
        return ((near &+ 3 &* side &+ 3 &* far &+ corner &+ 8) >> 3 &+ near) >> 1
    }

    @inline(__always)
    private static func channel(_ value: Int) -> UInt32 { UInt32(min(255, max(0, value >> 6))) }
}
