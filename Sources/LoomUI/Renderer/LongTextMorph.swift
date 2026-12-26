import Foundation
import LoomCore

protocol MorphedText {
    var string: String { get }
    var whole: CGRect { get }
    var lineCount: Int { get }
    var drawsLetters: Bool { get }
    var drawsLines: Bool { get }
    func sharesInk(with other: Self) -> Bool
    func sharesLines(with other: Self) -> Bool
    func bytes(of line: Int) -> Range<Int>
    func line(of byte: Int) -> Int
    func start(of line: Int) -> CGPoint
    func start(of letter: LoomTextMorph.Letter, in line: Int) -> (at: CGPoint, width: Double)?
    func metrics(of line: Int) -> LoomLineMetrics
    func letters(_ type: Typesetter, in part: (units: Range<Int>, bytes: Range<Int>)?, styles: inout [Span]) -> LoomTextMorph.Text?
}

extension Typesetter {
    fileprivate struct Shown<Side: MorphedText> {
        let side: Side
        let string: String
        let byteCount: Int
        let units: [Int]
        let window: Range<Int>

        init(_ side: Side, _ string: String, window: Range<Int>) {
            let utf8 = string.utf8
            var units = [0], count = 0
            if string.utf16.count != utf8.count {
                units.reserveCapacity(utf8.count + 1)
                for byte in utf8 {
                    count += byte & 0xC0 == 0x80 ? 0 : byte < 0xF0 ? 1 : 2
                    units.append(count)
                }
            }
            (self.side, self.string, self.byteCount, self.units) = (side, string, utf8.count, units)
            let edges = Typesetter.bytes(of: string, from: window.lowerBound, to: window.upperBound)
            self.window = Int(edges.lowerBound)..<Int(edges.upperBound)
        }

        var lines: Range<Int> { 0..<side.lineCount }
        var drawsLines: Bool { byteCount > 0 && side.drawsLines }

        func letter(_ range: Range<Int>) -> LoomTextMorph.Letter {
            LoomTextMorph.Letter(bytes: range, units: units.count == 1 ? range : units[range.lowerBound]..<units[range.upperBound])
        }

        func part(_ lines: Range<Int>, from: CGPoint = .zero) -> LoomTextMorph.Part {
            func cut(after line: Int) -> CGFloat {
                LoomTextMorph.lineCut(baseline: side.start(of: line).y, descent: side.metrics(of: line).descent, nextBaseline: side.start(of: line + 1).y, nextAscent: side.metrics(of: line + 1).ascent)
            }
            let box = side.whole.insetBy(dx: -64, dy: -64), first = side.bytes(of: lines.lowerBound).lowerBound
            let top = lines.lowerBound == 0 ? box.minY : cut(after: lines.lowerBound - 1), bottom = lines.upperBound == side.lineCount ? box.maxY : cut(after: lines.upperBound - 1)
            return LoomTextMorph.Part(letter(first..<max(first, side.bytes(of: lines.upperBound - 1).upperBound)), frame: CGRect(x: box.minX, y: top, width: box.width, height: max(0, bottom - top)), from: from)
        }

        func bands(_ lines: Range<Int>) -> LoomTextMorph.Text {
            var text = LoomTextMorph.Text(string)
            for group in LoomTextMorph.bandGroups(in: lines) { text.add(part(group)) }
            return text
        }
    }

    func morph<Side: MorphedText>(from old: Side, to new: Side, shift: CGPoint, curve: LoomCurve?, interrupting running: LoomTextMorph?, at time: Double) -> LoomTextMorph? {
        var styles: [Span] = []
        if let from = old.letters(self, in: nil, styles: &styles), let to = new.letters(self, in: nil, styles: &styles),
           let morph = LoomTextMorph(from: from, to: to, sameInk: old.sharesInk(with: new), shift: shift, curve: curve, interrupting: running, at: time) {
            return morph
        }
        let strings = (old.string, new.string), window = LoomTextMorph.Window(from: strings.0, to: strings.1)
        let from = Shown(old, strings.0, window: window.old), to = Shown(new, strings.1, window: window.new), keeps = old.sharesLines(with: new)
        if keeps, old.drawsLetters, new.drawsLetters {
            styles = []
            if let parts = parts(from, to, shift), let a = old.letters(self, in: (window.old, from.window), styles: &styles), let b = new.letters(self, in: (window.new, to.window), styles: &styles),
               let morph = LoomTextMorph(from: a, to: b, keeping: parts, around: window, shift: shift, curve: curve, at: time) {
                return morph
            }
        }
        return lines(from, to, keeps: keeps, shift, curve, at: time)
    }

    private func parts<Side: MorphedText>(_ old: Shown<Side>, _ new: Shown<Side>, _ shift: CGPoint) -> [LoomTextMorph.Part]? {
        var parts: [(bytes: Range<Int>, from: CGPoint)] = []
        let a = old.side, b = new.side
        for (range, delta) in [(0..<new.window.lowerBound, 0), (new.window.upperBound..<new.byteCount, new.window.upperBound - old.window.upperBound)] {
            var at = range.lowerBound, line = b.line(of: at), before = a.line(of: at - delta)
            while at < range.upperBound {
                while line + 1 < b.lineCount, b.bytes(of: line + 1).lowerBound <= at { line += 1 }
                while before + 1 < a.lineCount, a.bytes(of: before + 1).lowerBound + delta <= at { before += 1 }
                let next = min(range.upperBound, line + 1 < b.lineCount ? b.bytes(of: line + 1).lowerBound : .max, before + 1 < a.lineCount ? a.bytes(of: before + 1).lowerBound + delta : .max)
                let trimmed = LoomTextMorph.trimSpaces(in: new.string, bytes: at..<next)
                at = next
                guard !trimmed.isEmpty else { continue }
                guard let to = b.start(of: new.letter(trimmed), in: line), let from = a.start(of: old.letter(trimmed.lowerBound - delta..<trimmed.upperBound - delta), in: before),
                      abs(from.width - to.width) < 0.5 else { return nil }
                let move = CGPoint(x: from.at.x + shift.x - to.at.x, y: from.at.y + shift.y - to.at.y)
                if let last = parts.last, LoomTextMorph.isSameOffset(last.from, move) {
                    parts[parts.count - 1].bytes = last.bytes.lowerBound..<trimmed.upperBound
                } else {
                    guard parts.count < LoomTextMorph.maxLetters else { return nil }
                    parts.append((trimmed, move))
                }
            }
        }
        return parts.map { LoomTextMorph.Part(new.letter($0.bytes), from: $0.from) }
    }

    private func lines<Side: MorphedText>(_ old: Shown<Side>, _ new: Shown<Side>, keeps: Bool, _ shift: CGPoint, _ curve: LoomCurve?, at time: Double) -> LoomTextMorph? {
        guard old.drawsLines, new.drawsLines else { return nil }
        let a = old.lines, b = new.lines
        let changed: (old: Range<Int>, new: Range<Int>) = keeps
            ? LoomTextMorph.changedLines(old: a.map(old.side.bytes(of:)), new: b.map(new.side.bytes(of:)), window: (old.window, new.window))
            : (a, b)
        var parts: [LoomTextMorph.Part] = []
        for (range, before) in [(0..<changed.new.lowerBound, 0), (changed.new.upperBound..<b.count, a.count - b.count)] {
            for run in LoomTextMorph.coalescedRuns(in: range, move: { line in
                let from = old.side.start(of: line + before), to = new.side.start(of: line)
                return CGPoint(x: from.x + shift.x - to.x, y: from.y + shift.y - to.y)
            }) {
                parts.append(new.part(run.lines, from: run.move))
            }
        }
        return LoomTextMorph(linesFrom: old.bands(changed.old), to: new.bands(changed.new), keeping: parts, shift: shift, curve: curve, at: time)
    }
}

extension Typesetter.Placed: MorphedText {
    var whole: CGRect { CGRect(x: origin.x, y: origin.y, width: max(CGFloat(width), block.size.width), height: block.size.height) }
    var lineCount: Int { block.lines }
    var drawsLetters: Bool { content.splits && !content.secret && !block.truncated && block.strikes.isEmpty }
    var drawsLines: Bool { !content.secret && !content.marks.contains { $0.spoiler || $0.isEmoji } }

    func sharesInk(with other: Self) -> Bool { content.tint == other.content.tint }
    func sharesLines(with other: Self) -> Bool { sharesInk(with: other) && !block.truncated && !other.block.truncated && content.face == other.content.face }
    func bytes(of line: Int) -> Range<Int> { block.start(line)..<block.end(line) }
    func line(of byte: Int) -> Int { block.line(of: byte) }
    func metrics(of line: Int) -> LoomLineMetrics { block.lineMetrics[line] }

    func start(of line: Int) -> CGPoint {
        CGPoint(x: Double(origin.x) + block.lead(line, width: width, align: align), y: Double(origin.y) + block.baselines[line])
    }

    func frame(of bytes: Range<Int>, in line: Int) -> CGRect {
        let extent = block.extent(line, bytes), start = start(of: line)
        return CGRect(x: Double(start.x) + extent.left, y: Double(start.y) - block.ascent, width: extent.right - extent.left, height: block.ascent + block.descent)
    }

    func start(of letter: LoomTextMorph.Letter, in line: Int) -> (at: CGPoint, width: Double)? {
        let start = start(of: line), bytes = letter.bytes
        guard block.mirrored[line] else { return (CGPoint(x: Double(start.x) + block.x(line, bytes.lowerBound), y: Double(start.y)), 0) }
        let extents = block.extents(line, bytes.lowerBound, bytes.upperBound)
        guard extents.count == 1 else { return nil }
        return (CGPoint(x: Double(start.x) + extents[0].lowerBound, y: Double(start.y)), extents[0].upperBound - extents[0].lowerBound)
    }

    func letters(_ type: Typesetter, in part: (units: Range<Int>, bytes: Range<Int>)?, styles: inout [Span]) -> LoomTextMorph.Text? { type.letters(self, in: part, styles: &styles) }
}

private extension Typesetter.Content {
    var face: Face? { base ?? spans.first?.face }
}
