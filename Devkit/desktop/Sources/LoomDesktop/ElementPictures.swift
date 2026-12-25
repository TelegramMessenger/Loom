import CLoomHost
import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomUI

final class ElementPictures {
    private struct Key: Hashable {
        let element: ObjectIdentifier
        let isReduced: Bool
    }

    private final class Held {
        let link: ElementLink
        var sheet = PictureSheet()
        var texture: UInt32 = 0
        var turn = Int.min
        var changed = Int.min
        var isRefused = false

        init(_ link: ElementLink) { self.link = link }

        func show(_ next: UInt32) {
            if texture > 0 { loom_texture_close(texture) }
            texture = next
        }

        deinit { show(0) }
    }

    private var pictures: [Key: Held] = [:]
    private(set) var drawn = 0
    var openCount: Int { pictures.count }

    func texture(_ id: String, isReduced: Bool, for consumer: Element, scale: Double, in painter: Painter) -> (texture: UInt32, moves: Bool, isRefused: Bool) {
        painter.spoil()
        var root = consumer
        while let parent = root.parent { root = parent }
        guard let source = LoomElementTexture.source(id, for: consumer, in: root), !source.kind.isTransparent,
              let pixels = LoomElementTexture.pixels(source.layerFrame.size, scale: scale) else { return (0, false, false) }
        let key = Key(element: ObjectIdentifier(source), isReduced: isReduced), known = pictures[key].flatMap { $0.link === source.link ? $0 : nil }
        let held = known ?? Held(source.link)
        pictures[key] = held
        guard held.turn != painter.turn else { return (held.texture, false, held.isRefused) }
        held.turn = painter.turn
        let size = CGSize(width: Double(pixels.width) / scale, height: Double(pixels.height) / scale)
        switch held.sheet.draw(size, scale: scale, with: painter, { painter.picture(source, on: $0) }) {
        case .unchanged: break
        case .failed:
            held.show(0)
            held.isRefused = false
        case let .drawn(width, height, texels):
            drawn += 1
            var bgra: [UInt8] = []
            bgra.reserveCapacity(texels.count * 4)
            for texel in texels {
                bgra.append(texel.z)
                bgra.append(texel.y)
                bgra.append(texel.x)
                bgra.append(texel.w)
            }
            held.show(loom_texture_load(UInt32(width), UInt32(height), bgra, bgra.count, [], 0, isReduced))
            held.isRefused = held.texture == 0
            let moves = known != nil && held.changed >= painter.turn - 1
            held.changed = painter.turn
            return (held.texture, moves, held.isRefused)
        }
        return (held.texture, false, held.isRefused)
    }

    func retry() {
        for held in pictures.values where held.isRefused { (held.sheet, held.isRefused) = (PictureSheet(), false) }
    }

    func close(before turn: Int) -> Bool {
        let count = pictures.count
        pictures = pictures.filter { $0.value.turn >= turn }
        return pictures.count < count
    }
}
