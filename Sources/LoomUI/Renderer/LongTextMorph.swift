import Foundation
import LoomCore

extension Typesetter {
    fileprivate struct Shown {
        let placed: Placed
        let string: String
        let byteCount: Int
        let units: [Int]
        let window: Range<Int>

        init(_ placed: Placed, _ string: String, window: Range<Int>) {
            let utf8 = string.utf8
            var units = [0], count = 0
            if string.utf16.count != utf8.count {
                units.reserveCapacity(utf8.count + 1)
                for byte in utf8 {
                    count += byte & 0xC0 == 0x80 ? 0 : byte < 0xF0 ? 1 : 2
                    units.append(count)
                }
            }
            (self.placed, self.string, self.byteCount, self.units) = (placed, string, utf8.count, units)
            let edges = Typesetter.bytes(of: string, from: window.lowerBound, to: window.upperBound)
            self.window = Int(edges.lowerBound)..<Int(edges.upperBound)
        }

        var block: TextBlock { placed.block }
        var drawsLines: Bool { byteCount > 0 && !placed.content.secret && !placed.content.marks.contains { $0.spoiler || $0.isEmoji } }

        func letter(_ range: Range<Int>) -> LoomTextMorph.Letter {
            LoomTextMorph.Letter(bytes: range, units: units.count == 1 ? range : units[range.lowerBound]..<units[range.upperBound])
        }

        func start(_ line: Int) -> CGPoint {
            CGPoint(x: Double(placed.origin.x) + block.lead(line, width: placed.width, align: placed.align), y: Double(placed.origin.y) + block.baselines[line])
        }

        func start(_ line: Int, _ range: Range<Int>) -> (at: CGPoint, width: Double)? {
            let start = start(line)
            guard block.mirrored[line] else { return (CGPoint(x: Double(start.x) + block.x(line, range.lowerBound), y: Double(start.y)), 0) }
            let extents = block.extents(line, range.lowerBound, range.upperBound)
            guard extents.count == 1 else { return nil }
            return (CGPoint(x: Double(start.x) + extents[0].lowerBound, y: Double(start.y)), extents[0].upperBound - extents[0].lowerBound)
        }

        func part(_ lines: Range<Int>, from: CGPoint = .zero) -> LoomTextMorph.Part {
            func cut(after line: Int) -> CGFloat {
                let metrics = block.lineMetrics
                return LoomTextMorph.lineCut(baseline: start(line).y, descent: metrics[line].descent, nextBaseline: start(line + 1).y, nextAscent: metrics[line + 1].ascent)
            }
            let size = CGSize(width: max(CGFloat(placed.width), block.size.width), height: block.size.height)
            let box = CGRect(origin: placed.origin, size: size).insetBy(dx: -64, dy: -64), first = block.start(lines.lowerBound)
            let top = lines.lowerBound == 0 ? box.minY : cut(after: lines.lowerBound - 1), bottom = lines.upperBound == block.lines ? box.maxY : cut(after: lines.upperBound - 1)
            return LoomTextMorph.Part(letter(first..<max(first, block.end(lines.upperBound - 1))), frame: CGRect(x: box.minX, y: top, width: box.width, height: max(0, bottom - top)), from: from)
        }

        func bands(_ lines: Range<Int>) -> LoomTextMorph.Text {
            var text = LoomTextMorph.Text(string)
            for group in LoomTextMorph.bandGroups(in: lines) { text.add(part(group)) }
            return text
        }
    }

    func morph(from old: Placed, to new: Placed, shift: CGPoint, curve: LoomCurve?, interrupting running: LoomTextMorph?, at time: Double) -> LoomTextMorph? {
        let sameInk = old.content.tint == new.content.tint
        var styles: [Span] = []
        if let from = letters(old, styles: &styles), let to = letters(new, styles: &styles),
           let morph = LoomTextMorph(from: from, to: to, sameInk: sameInk, shift: shift, curve: curve, interrupting: running, at: time) {
            return morph
        }
        let strings = (old.string, new.string), window = LoomTextMorph.Window(from: strings.0, to: strings.1)
        let from = Shown(old, strings.0, window: window.old), to = Shown(new, strings.1, window: window.new)
        let keeps = sameInk && !old.block.truncated && !new.block.truncated && old.content.face == new.content.face
        if keeps, old.drawsLetters, new.drawsLetters {
            styles = []
            if let parts = parts(from, to, shift), let a = letters(old, in: (window.old, from.window), styles: &styles), let b = letters(new, in: (window.new, to.window), styles: &styles),
               let morph = LoomTextMorph(from: a, to: b, keeping: parts, around: window, shift: shift, curve: curve, at: time) {
                return morph
            }
        }
        return lines(from, to, keeps: keeps, shift, curve, at: time)
    }

    private func parts(_ old: Shown, _ new: Shown, _ shift: CGPoint) -> [LoomTextMorph.Part]? {
        var parts: [(bytes: Range<Int>, from: CGPoint)] = []
        for (range, delta) in [(0..<new.window.lowerBound, 0), (new.window.upperBound..<new.byteCount, new.window.upperBound - old.window.upperBound)] {
            var at = range.lowerBound, line = new.block.line(of: at), before = old.block.line(of: at - delta)
            while at < range.upperBound {
                while line + 1 < new.block.lines, new.block.start(line + 1) <= at { line += 1 }
                while before + 1 < old.block.lines, old.block.start(before + 1) + delta <= at { before += 1 }
                let next = min(range.upperBound, line + 1 < new.block.lines ? new.block.start(line + 1) : .max, before + 1 < old.block.lines ? old.block.start(before + 1) + delta : .max)
                let trimmed = LoomTextMorph.trimSpaces(in: new.string, bytes: at..<next)
                at = next
                guard !trimmed.isEmpty else { continue }
                guard let to = new.start(line, trimmed), let from = old.start(before, trimmed.lowerBound - delta..<trimmed.upperBound - delta), abs(from.width - to.width) < 0.5 else { return nil }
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

    private func lines(_ old: Shown, _ new: Shown, keeps: Bool, _ shift: CGPoint, _ curve: LoomCurve?, at time: Double) -> LoomTextMorph? {
        guard old.drawsLines, new.drawsLines else { return nil }
        let a = old.block, b = new.block
        let changed: (old: Range<Int>, new: Range<Int>) = keeps
            ? LoomTextMorph.changedLines(old: (0..<a.lines).map { a.start($0)..<a.end($0) }, new: (0..<b.lines).map { b.start($0)..<b.end($0) }, window: (old.window, new.window))
            : (0..<a.lines, 0..<b.lines)
        var parts: [LoomTextMorph.Part] = []
        for (range, before) in [(0..<changed.new.lowerBound, 0), (changed.new.upperBound..<b.lines, a.lines - b.lines)] {
            for run in LoomTextMorph.coalescedRuns(in: range, move: { line in
                let from = old.start(line + before), to = new.start(line)
                return CGPoint(x: from.x + shift.x - to.x, y: from.y + shift.y - to.y)
            }) {
                parts.append(new.part(run.lines, from: run.move))
            }
        }
        return LoomTextMorph(linesFrom: old.bands(changed.old), to: new.bands(changed.new), keeping: parts, shift: shift, curve: curve, at: time)
    }
}

extension Typesetter.Placed {
    var drawsLetters: Bool { content.splits && !content.secret && !block.truncated && block.strikes.isEmpty }
}

private extension Typesetter.Content {
    var face: Face? { base ?? spans.first?.face }
}
