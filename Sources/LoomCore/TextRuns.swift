import Foundation

public struct LoomTextEdits {
    public var text: String { String(decoding: units, as: UTF16.self) }
    public let ranges: [NSRange?]
    fileprivate let units: [UInt16]

    public init?(_ text: String, marks: [(range: NSRange, replacement: String?)]) {
        guard text.utf8.count <= VM.stringLimit, marks.count <= VM.collectionLimit else { return nil }
        let source = Array(text.utf16)
        func boundary(_ index: Int) -> Int {
            guard index > 0, index < source.count, UTF16.isTrailSurrogate(source[index]),
                  UTF16.isLeadSurrogate(source[index - 1]) else { return index }
            return index - 1
        }
        var mapped = marks.map { mark -> NSRange? in
            let r = mark.range
            guard r.location >= 0, r.location <= source.count, r.length >= 0 else { return nil }
            let start = boundary(r.location)
            let end = boundary(r.location + min(r.length, source.count - r.location))
            guard start < end || (r.length == 0 && mark.replacement != nil) else { return nil }
            return NSRange(location: start, length: end - start)
        }
        let edits = marks.indices.compactMap { i -> (index: Int, range: NSRange, text: String)? in
            guard let value = marks[i].replacement, let range = mapped[i] else { return nil }
            return (i, range, value)
        }.sorted { ($0.range.location, min(1, $0.range.length), $0.index) < ($1.range.location, min(1, $1.range.length), $1.index) }
        guard !edits.isEmpty else {
            units = source
            ranges = mapped
            return
        }
        var output: [UInt16] = []
        var changes: [(from: NSRange, to: NSRange)] = []
        var cursor = 0
        for edit in edits {
            let start = edit.range.location
            guard start >= cursor else {
                mapped[edit.index] = nil
                continue
            }
            output.append(contentsOf: source[cursor..<start])
            guard edit.text.utf8.count <= VM.stringLimit - output.count else { return nil }
            let destination = NSRange(location: output.count, length: edit.text.utf16.count)
            output.append(contentsOf: edit.text.utf16)
            mapped[edit.index] = destination.length > 0 ? destination : nil
            changes.append((edit.range, destination))
            cursor = NSMaxRange(edit.range)
        }
        output.append(contentsOf: source[cursor...])
        guard String(decoding: output, as: UTF16.self).utf8.count <= VM.stringLimit else { return nil }
        func position(_ offset: Int, upper: Bool) -> Int {
            var lo = 0, hi = changes.count
            while lo < hi {
                let mid = (lo + hi) / 2
                let r = changes[mid].from
                if NSMaxRange(r) > offset || (upper && r.length == 0 && r.location == offset) {
                    hi = mid
                } else {
                    lo = mid + 1
                }
            }
            if lo < changes.count, offset > changes[lo].from.location {
                return upper ? NSMaxRange(changes[lo].to) : changes[lo].to.location
            }
            guard lo > 0 else { return offset }
            let prior = changes[lo - 1]
            return offset + NSMaxRange(prior.to) - NSMaxRange(prior.from)
        }
        for i in marks.indices where marks[i].replacement == nil {
            guard let r = mapped[i] else { continue }
            let start = position(r.location, upper: false)
            let end = position(NSMaxRange(r), upper: true)
            mapped[i] = start < end ? NSRange(location: start, length: end - start) : nil
        }
        ranges = mapped
        units = output
    }
}

extension VM {
    private static let markRangeKeys: Set<String> = ["offset", "length", "text", "replacement"]

    static func textRuns(_ text: String, marks: [Value], base: LoomRecord?) -> Value {
        var fields: [LoomRecord] = []
        var edits: [(range: NSRange, replacement: String?)] = []
        for mark in marks.prefix(collectionLimit) {
            guard case let .record(record) = mark, let offset = record["offset"]?.asInt, let count = record["length"]?.asInt else { continue }
            fields.append(record)
            edits.append((NSRange(location: offset, length: count), record["replacement"]?.asString))
        }
        guard let resolved = LoomTextEdits(text, marks: edits) else { return .null }
        let units = resolved.units
        guard !units.isEmpty else { return .list([]) }
        var initial = base?.dictionary ?? [:]
        if base != nil { for key in markRangeKeys { initial[key] = nil } }
        struct SpanRange {
            let order: Int
            let start: Int
            let end: Int
            let fields: [(String, Value)]
            let hasSpoiler: Bool
        }
        var ranges: [SpanRange] = []
        ranges.reserveCapacity(fields.count)
        var cuts: Set<Int> = [0, units.count]
        for (order, (range, record)) in zip(resolved.ranges, fields).enumerated() {
            guard let range else { continue }
            let start = range.location
            let end = NSMaxRange(range)
            var filtered: [(String, Value)] = []
            filtered.reserveCapacity(record.count)
            var hasSpoiler = false
            for (key, value) in record where !markRangeKeys.contains(key) {
                filtered.append((key, value))
                if key == "spoiler", value.isTruthy { hasSpoiler = true }
            }
            ranges.append(SpanRange(order: order, start: start, end: end, fields: filtered, hasSpoiler: hasSpoiler))
            cuts.insert(start)
            cuts.insert(end)
        }
        if ranges.isEmpty {
            initial["text"] = .string(String(decoding: units, as: UTF16.self))
            return .list([.record(initial)])
        }
        var points = cuts.sorted()
        let mergedTail = points.count > LoomSpans.maxSpans + 1
        if mergedTail { points.removeSubrange(LoomSpans.maxSpans..<(points.count - 1)) }
        ranges.sort { $0.start == $1.start ? $0.order < $1.order : $0.start < $1.start }
        var spans: [Value] = []
        spans.reserveCapacity(points.count - 1)
        var active: [SpanRange] = []
        var nextIndex = 0
        for (from, to) in zip(points, points.dropFirst()) {
            if !active.isEmpty { active.removeAll { $0.end <= from } }
            var inserted = false
            while nextIndex < ranges.count, ranges[nextIndex].start <= from {
                let candidate = ranges[nextIndex]
                nextIndex += 1
                if candidate.end > from {
                    active.append(candidate)
                    inserted = true
                }
            }
            if inserted, active.count > 1 { active.sort { $0.order < $1.order } }
            var span = initial
            let isMergedTail = mergedTail && to == units.count
            for range in active where !isMergedTail || range.end >= to {
                for (key, value) in range.fields { span[key] = value }
            }
            if isMergedTail {
                var spoiler = active.contains(where: \.hasSpoiler)
                if !spoiler {
                    var scan = nextIndex
                    while scan < ranges.count {
                        if ranges[scan].end > from, ranges[scan].hasSpoiler {
                            spoiler = true
                            break
                        }
                        scan += 1
                    }
                }
                if spoiler { span["spoiler"] = .bool(true) }
            }
            span["text"] = .string(String(decoding: units[from..<to], as: UTF16.self))
            spans.append(.record(span))
        }
        return .list(spans)
    }
}
