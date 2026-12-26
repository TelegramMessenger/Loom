#if !LOOM_ANDROID_DEMO
import CLoomHost
import Foundation
import Loom2D
import LoomCore

struct WeakPhysicsLetters {
    weak var value: DesktopPhysicsLetters?
}

final class DesktopPhysicsLetters: LoomPhysicsLetters {
    static var maxLetters: Int { LoomTextPathLayout.maxPhysicsLetters }

    private struct Entry {
        let piece: LoomTextPiece
        let frame: CGRect
    }

    let frames: [CGRect]
    private var entries: [Entry]
    private var transforms: [P2LetterTransform]
    private weak var element: Element?
    private weak var type: Typesetter?
    private let block: TextBlock
    private let text: String
    private let align: Align
    private let width: Double
    private let origin: CGPoint
    private var ended = false
    private var onEnd: (() -> Void)?

    var isActive: Bool {
        guard !ended, let element, let type, element.kind == .text else { return false }
        let current = type.placed(element)
        return current.block === block && current.string == text && current.align == align && current.width == width && current.origin == origin
    }

    init?(element: Element, type: Typesetter, onEnd: (() -> Void)? = nil) {
        guard element.kind == .text else { return nil }
        let placed = type.placed(element), block = placed.block, string = placed.string
        var entries: [Entry] = [], frames: [CGRect] = [], overflowed = false
        placed.forEachLetterPiece(text: string, includeSpaces: false) { line, from, next, _, piece in
            guard entries.count < Self.maxLetters else {
                if piece.id != 0 { loom_text_free(piece.id) }
                overflowed = true
                return false
            }
            guard piece.id != 0, piece.count > 0 else {
                if piece.id != 0 { loom_text_free(piece.id) }
                return true
            }
            let extent = block.extent(line, from..<next), baseline = Double(placed.origin.y) + block.baselines[line]
            let left = Double(placed.origin.x) + block.lead(line, width: placed.width, align: placed.align) + extent.left
            let frame = CGRect(x: left, y: baseline - block.ascent, width: extent.right - extent.left, height: block.ascent + block.descent)
            entries.append(Entry(piece: piece, frame: frame))
            frames.append(frame)
            return true
        }
        guard !overflowed, !entries.isEmpty else {
            for entry in entries where entry.piece.id != 0 { loom_text_free(entry.piece.id) }
            return nil
        }
        self.element = element
        self.type = type
        self.block = block
        self.text = string
        self.align = placed.align
        self.width = placed.width
        self.origin = placed.origin
        self.entries = entries
        self.frames = frames
        self.transforms = Array(repeating: P2LetterTransform(dx: 0, dy: 0, cos: 1, sin: 0), count: entries.count)
        self.onEnd = onEnd
    }

    deinit { end() }

    func setTransform(_ index: Int, _ transform: P2LetterTransform) {
        guard !ended, transforms.indices.contains(index) else { return }
        transforms[index] = transform
    }

    func end() {
        guard !ended else { return }
        ended = true
        for entry in entries where entry.piece.id != 0 { loom_text_free(entry.piece.id) }
        entries = []
        transforms = []
        onEnd?()
        onEnd = nil
    }

    func draw(_ placed: Typesetter.Placed, _ c: Canvas, _ visible: Area) -> Bool {
        guard isActive else { return false }
        c.backgrounds(of: placed)
        for i in entries.indices {
            let entry = entries[i], tf = transforms[i], cx = Double(entry.frame.midX), cy = Double(entry.frame.midY)
            c.drawTurnedPiece(entry.piece, of: placed, away: .translation(-cx, -cy),
                              turn: Affine(a: Double(tf.cos), b: Double(tf.sin), c: -Double(tf.sin), d: Double(tf.cos)),
                              back: .translation(cx + Double(tf.dx), cy + Double(tf.dy)), visible: visible)
        }
        return true
    }
}
#endif
