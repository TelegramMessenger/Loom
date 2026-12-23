#if os(Linux) || os(Windows)
import CLoomHost
import Loom3D

final class ScenePictures {
    private struct Shared {
        weak var picture: ScenePicture3D?
    }

    private let images: Images
    private var shared: [String: Shared] = [:]
    private var refused: Set<String> = []

    init(_ images: Images) { self.images = images }

    func picture(_ name: String) -> ScenePicture3D? {
        if let known = shared[name]?.picture { return known }
        guard case let .bitmap(id, _)? = images.art(name), loom_image_state(id) == 1 else { return nil }
        let width = Int(loom_image_width(id)), height = Int(loom_image_height(id))
        var isRead = false
        let made = ScenePicture3D(width: width, height: height) { count in
            isRead = true
            var bytes = [UInt8](repeating: 0, count: count)
            return loom_image_copy(id, &bytes, count) ? bytes : nil
        }
        if !isRead, refused.insert(name).inserted { Log.warn("\(name): \(width) x \(height) px is too large for a 3D surface") }
        shared[name] = Shared(picture: made)
        return made
    }
}
#endif
