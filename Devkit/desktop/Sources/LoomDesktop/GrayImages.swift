import CLoomHost
import LoomCore

final class GrayImages {
    private var vectors: [String: LoomVector] = [:]
    private var pictures: [UInt32: UInt32] = [:]

    func vector(_ name: String, _ vector: LoomVector) -> LoomVector {
        if let known = vectors[name] { return known }
        let made = LoomVector(vector.content.recolored(LoomLinearGray.rgba))
        vectors[name] = made
        return made
    }

    func picture(_ id: UInt32) -> UInt32? {
        if let known = pictures[id] { return known }
        let width = Int(loom_image_width(id)), height = Int(loom_image_height(id))
        guard width > 0, height > 0 else { return nil }
        let count = width * height * 4
        var pixels = [UInt8](repeating: 0, count: count)
        guard loom_image_copy(id, &pixels, count), LoomLinearGray.convert(&pixels, width: width, height: height, row: width * 4) else { return nil }
        let made = loom_image_made(pixels, count, UInt32(width))
        guard made > 0 else { return nil }
        pictures[id] = made
        return made
    }
}
