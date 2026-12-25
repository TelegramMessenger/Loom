import CLoomHost
import LoomCore
import LoomGeometry

extension Typesetter.Placed {
    func forEachLetterPiece(text: String, includeSpaces: Bool, _ body: (Int, Int, Int, Double, LoomTextPiece) -> Bool) {
        let bytes = text.utf8
        var lineStart = 0.0
        for line in 0..<block.lines {
            let cut = block.truncated && line == block.lines - 1, start = min(block.start(line), bytes.count), end = cut ? bytes.count : min(block.end(line), bytes.count)
            var from = start
            for character in text[bytes.index(bytes.startIndex, offsetBy: start)..<bytes.index(bytes.startIndex, offsetBy: max(start, end))] {
                let next = from + character.utf8.count
                var piece = LoomTextPiece(id: 0, count: 0)
                if !character.isWhitespace {
                    piece = loom_text_piece(block.id, UInt32(from), UInt32(next), false)
                    if piece.id == 0, cut { piece = loom_text_piece(block.id, UInt32(from), UInt32(next), true) }
                } else if !includeSpaces { from = next; continue }
                if !body(line, from, next, lineStart, piece) { return }
                from = next
            }
            lineStart += block.widths[line]
        }
    }
}

extension Canvas {
    func drawTurnedPiece(_ piece: LoomTextPiece, of placed: Typesetter.Placed, away: Affine, turn: Affine, back: Affine, visible: Area) {
        var canvas = self
        canvas.t = away.then(turn).then(back).then(t)
        if canvas.turned(visible, { inner, _ in inner.textPiece(piece, of: placed) }) { return }
        if !canvas.t.isStraight { canvas.t = away.then(back).then(t) }
        canvas.textPiece(piece, of: placed)
    }
}

final class TextAlongPath {
    private struct Letter {
        let piece: LoomTextPiece
        let line: Int
        let extent: Range<Double>
        let lineStart: Double
        let location: Int
    }

    private struct Shape: Equatable {
        let block: ObjectIdentifier
        let align: Align
        let width: Double
        let origin: CGPoint
        let centered: Bool
        let copies: Int
        let tracking: CGFloat
    }

    private var block: TextBlock?
    private var letters: [Letter] = []
    private var shape: Shape?
    private(set) var places: [LoomTextPathLayout.ClusterLayout] = []
    private var spec: LoomTextPathSpec?
    private var last: Double?
    private var turn: Int?
    private(set) var travelled: CGFloat = 0
    private(set) var isMoving = false

    deinit { free() }

    private func free() {
        for letter in letters { loom_text_free(letter.piece.id) }
        letters = []
    }

    func advance(_ spec: LoomTextPathSpec, at time: Double, moves: Bool) {
        if spec != self.spec { (self.spec, last, travelled) = (spec, nil, 0) }
        if moves, let last { travelled += CGFloat(max(0, time - last)) * spec.speed }
        last = moves ? time : nil
    }

    private func shape(_ placed: Typesetter.Placed, _ spec: LoomTextPathSpec) {
        let block = placed.block
        let next = Shape(block: ObjectIdentifier(block), align: placed.align, width: placed.width, origin: placed.origin, centered: spec.centered, copies: spec.copies, tracking: spec.tracking)
        guard next != shape else { return }
        if block !== self.block {
            free()
            self.block = block
            letters = Self.letters(of: placed)
        }
        shape = next
        var pens: [LoomTextPathLayout.PenKey: LoomTextPathLayout.Pen] = [:]
        for letter in letters {
            let advance = CGFloat(letter.extent.upperBound - letter.extent.lowerBound)
            pens[.init(line: letter.line, location: letter.location)] = .init(x: CGFloat(letter.extent.lowerBound), advance: advance, lineStart: CGFloat(letter.lineStart))
        }
        let glyphs = letters.map { letter in
            let origin = CGPoint(x: block.lead(letter.line, width: placed.width, align: placed.align), y: block.baselines[letter.line])
            let size = letter.piece.id == 0 ? CGSize.zero : CGSize(width: max(1, letter.extent.upperBound - letter.extent.lowerBound), height: max(1, block.ascent + block.descent))
            let corner = CGPoint(x: Double(placed.origin.x + origin.x) + letter.extent.lowerBound, y: Double(placed.origin.y + origin.y) - block.ascent)
            return LoomTextPathLayout.GlyphInput(line: letter.line, location: letter.location, frame: CGRect(origin: corner, size: size), origin: origin)
        }
        places = LoomTextPathLayout.clusterLayouts(lineCount: block.lines, boxHeight: block.size.height, atlasOrigin: placed.origin, pens: pens, glyphs: glyphs,
                                                   centered: spec.centered, copies: spec.copies, tracking: spec.tracking)
    }

    private static func letters(of placed: Typesetter.Placed) -> [Letter] {
        var letters: [Letter] = []
        placed.forEachLetterPiece(text: placed.text, includeSpaces: true) { line, from, next, lineStart, piece in
            guard letters.count < LoomTextPathLayout.maxClusters else { if piece.id != 0 { loom_text_free(piece.id) }; return false }
            let extent = placed.block.extent(line, from..<next)
            if extent.left < extent.right { letters.append(Letter(piece: piece, line: line, extent: extent.left..<extent.right, lineStart: lineStart, location: from)) }
            else if piece.id != 0 { loom_text_free(piece.id) }
            return true
        }
        return letters
    }

    func draw(_ placed: Typesetter.Placed, along spec: LoomTextPathSpec, in bounds: CGRect, _ c: Canvas, _ visible: Area, at time: Double, lag: Double, turn: Int, moves: Bool) -> Bool {
        guard placed.content.splits else { return false }
        if turn != self.turn {
            self.turn = turn
            advance(spec, at: time, moves: moves)
        }
        shape(placed, spec)
        isMoving = false
        let path = LoomRoundedRectPath(rect: spec.rect ?? bounds, radius: spec.radius), spacing = path.length / CGFloat(spec.copies)
        let passed = max(0, travelled - CGFloat(lag) * spec.speed), height = placed.block.ascent + placed.block.descent
        for place in places {
            let letter = letters[place.glyphIndex], at = path.point(at: place.distance + spec.offset + passed + CGFloat(place.copy) * spacing, inset: spec.inset)
            let away = Affine.translation(-Double(place.center.x), -Double(place.center.y)), turn = Affine.rotation(Double(at.angle)), back = Affine.translation(Double(at.point.x), Double(at.point.y))
            let width = letter.extent.upperBound - letter.extent.lowerBound
            let reach = CGRect(x: Double(place.center.x) - width / 2 - height, y: Double(place.center.y) - height * 2, width: width + height * 2, height: height * 4)
            guard away.then(turn).then(back).then(c.t).area(reach).touches(visible) else { continue }
            isMoving = isMoving || moves && spec.speed > 0 && path.length > 0
            c.drawTurnedPiece(letter.piece, of: placed, away: away, turn: turn, back: back, visible: visible)
        }
        return true
    }
}
