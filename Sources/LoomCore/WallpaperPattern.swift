import Foundation

public struct LoomWallpaperPatternArgs: Equatable {
    public var size: CGSize?
    public var tiled: Bool
    public var blend: Bool
    public var opacity: Float
    public var fromBottom: Bool

    public init(size: CGSize? = nil, tiled: Bool, blend: Bool, opacity: Float, fromBottom: Bool) {
        self.size = size
        self.tiled = tiled
        self.blend = blend
        self.opacity = opacity
        self.fromBottom = fromBottom
    }
}

public final class LoomWallpaperPattern {
    public private(set) var name = ""
    public private(set) var image: LoomPixelImage?
    public var args: LoomWallpaperPatternArgs?
    private var cancel: (() -> Void)?
    private var generation = 0

    public init() {}

    deinit { cancel?() }

    public func load(_ next: String, start: (_ done: @escaping (LoomPixelImage?) -> Void) -> (() -> Void)?, arrived: @escaping () -> Void) -> LoomPixelImage? {
        if next == name { return image }
        drop()
        name = next
        let current = generation
        var synchronous = true
        let started = start { [weak self] image in
            guard let self, self.generation == current else { return }
            self.image = image
            if !synchronous { arrived() }
        }
        synchronous = false
        if generation == current { cancel = started } else { started?() }
        return image
    }

    public func drop() {
        guard !name.isEmpty || cancel != nil else { return }
        cancel?()
        cancel = nil
        name = ""
        image = nil
        args = nil
        generation += 1
    }
}
