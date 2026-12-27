import CLoomBridge
import Foundation
import LoomBridge
import LoomGame

struct LoomAsepriteReply {
    private let bytes: [UInt8]
    private var at = 1

    init(_ answer: LoomBridgeAnswer) throws {
        guard let bytes = try? answer.bytes(), let tag = bytes.first else { throw Self.broken }
        guard tag == 0 else { throw LoomAsepriteError(String(decoding: bytes.dropFirst(), as: UTF8.self)) }
        self.bytes = bytes
    }

    private static var broken: LoomAsepriteError { LoomAsepriteError("aseprite file cannot be read") }

    private mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, bytes.count - at >= count else { throw Self.broken }
        defer { at += count }
        return bytes[at ..< at + count]
    }

    private mutating func word() throws -> UInt32 {
        try take(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    private mutating func number() throws -> Int { Int(try word()) }
    private mutating func signed() throws -> Int32 { Int32(bitPattern: try word()) }
    private mutating func block() throws -> [UInt8] { Array(try take(try number())) }
    private mutating func text() throws -> String { String(decoding: try take(try number()), as: UTF8.self) }

    private mutating func list<T>(_ item: (inout Self) throws -> T) throws -> [T] {
        let count = try number()
        guard count <= bytes.count - at else { throw Self.broken }
        var items: [T] = []
        items.reserveCapacity(count)
        for _ in 0 ..< count { items.append(try item(&self)) }
        return items
    }

    mutating func document(source: [UInt8]) throws -> LoomAsepriteDocument {
        let id = UInt64(try word()) | UInt64(try word()) << 32
        let held = id == 0 ? nil : try? LoomBridgeObject(LoomBridgeAnswer(id: id, length: 0, state: LOOM_BRIDGE_DONE))
        guard id == 0 || held != nil else { throw Self.broken }
        let width = try number(), height = try number(), depth = try number()
        let transparent = try word(), compositesGroups = try number() != 0
        let layers = try list { try $0.layer() }
        let frames = try list { reply in
            LoomAsepriteDocument.Frame(duration: try reply.number(), cels: try reply.list { try $0.cel(source, held) })
        }
        let tags = try list { reply in
            let name = try reply.text(), from = try reply.number(), to = try reply.number()
            guard let direction = LoomAsepriteDocument.TagDirection(rawValue: try reply.number()) else { throw Self.broken }
            return LoomAsepriteDocument.Tag(name: name, from: from, to: to, direction: direction, repeatCount: try reply.number())
        }
        var sliceName = ""
        let slices = try list { try $0.slice(named: &sliceName) }
        let palette = try list { try $0.word() }
        var document = LoomAsepriteDocument(width: width, height: height, depth: depth, transparentIndex: transparent == .max ? nil : Int(transparent), frames: frames, layers: layers, compositesGroups: compositesGroups, tags: tags, slices: slices, palette: palette)
        document.source = LoomAsepriteSource(bytes: source, held: held)
        return document
    }

    private mutating func layer() throws -> LoomAsepriteDocument.Layer {
        let name = try text()
        guard let kind = LoomAsepriteDocument.Layer.Kind(rawValue: try number()) else { throw Self.broken }
        return LoomAsepriteDocument.Layer(name: name, kind: kind, visible: try number() != 0, opacity: try number(), blendMode: try number(), childLevel: try number(), isBackground: try number() != 0)
    }

    private mutating func cel(_ source: [UInt8], _ held: LoomBridgeObject?) throws -> LoomAsepriteDocument.Cel {
        let layer = try number(), x = Int(try signed()), y = Int(try signed()), opacity = try number(), zIndex = Int(try signed())
        let width = try number(), height = try number()
        let kind: LoomAsepriteDocument.Cel.Kind
        let pixels: LoomAsepritePixels
        switch try number() {
        case 0:
            let start = try number(), count = try number()
            guard start <= source.count, count <= source.count - start else { throw Self.broken }
            (kind, pixels) = (.raw, LoomAsepritePixels(source[start ..< start + count]))
        case 1:
            (kind, pixels) = (.linked(frame: try number()), .empty)
        default:
            let index = try number(), count = try number()
            guard count == 0 || held != nil else { throw Self.broken }
            (kind, pixels) = (.compressed, held.map { count == 0 ? LoomAsepritePixels.empty : LoomAsepritePixels($0, index: index, count: count) } ?? LoomAsepritePixels.empty)
        }
        return LoomAsepriteDocument.Cel(layer: layer, x: x, y: y, opacity: opacity, zIndex: zIndex, kind: kind, width: width, height: height, held: pixels)
    }

    private mutating func slice(named name: inout String) throws -> LoomAsepriteDocument.Slice {
        if try number() != 0 { name = try text() }
        let frame = try number()
        let x = try signed(), y = try signed(), width = try signed(), height = try signed()
        var ninePatch: LoomAsepriteDocument.Slice.NinePatch?
        if try number() != 0 { ninePatch = .init(x: try signed(), y: try signed(), width: try signed(), height: try signed()) }
        var pivot: LoomAsepriteDocument.Slice.Pivot?
        if try number() != 0 { pivot = .init(x: try signed(), y: try signed()) }
        return LoomAsepriteDocument.Slice(name: name, frame: frame, x: x, y: y, width: width, height: height, ninePatch: ninePatch, pivot: pivot)
    }

    static func frames(of document: LoomAsepriteDocument, _ answer: LoomBridgeAnswer) throws -> [LoomAsepriteCompositedFrame] {
        if answer.length > 0 {
            _ = try LoomAsepriteReply(answer)
            throw broken
        }
        guard let kept = try? LoomBridgeObject(answer) else { throw broken }
        return try document.frames.indices.map { index in
            var pixels = [UInt8](repeating: 0, count: document.width * document.height * 4)
            guard kept.use({ loom_aseprite_frame($0, index, &pixels, pixels.count) }) else { throw broken }
            return LoomAsepriteCompositedFrame(duration: document.frames[index].duration, width: document.width, height: document.height, pixels: pixels)
        }
    }

    mutating func sprite(named: String) throws -> LoomAsepriteSpriteBuild {
        let width = try number(), height = try number(), frameWidth = try number(), frameHeight = try number()
        let columns = try number(), margin = Int(try signed()), spacing = Int(try signed())
        let palette = try list { try $0.word() }
        let art = LoomPixelArt(width: width, height: height, palette: palette, indices: try block())
        let clips = try list { reply in
            let name = try reply.text(), fps = Float(bitPattern: try reply.word()), loop = try reply.number() != 0
            let frames = try reply.list { try $0.signed() }
            let holds = try reply.list { reply in
                let low = UInt64(try reply.word())
                return Double(bitPattern: low | UInt64(try reply.word()) << 32)
            }
            return LoomSpriteClip(name: name, frames: frames, fps: fps, holds: holds, loop: loop)
        }
        let sheet = LoomSpriteSheet(image: named, frameWidth: frameWidth, frameHeight: frameHeight, columns: columns, margin: margin, spacing: spacing, clips: clips)
        return LoomAsepriteSpriteBuild(sheet: sheet, art: art)
    }
}
