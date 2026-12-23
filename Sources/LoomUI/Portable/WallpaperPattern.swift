import Foundation
import LoomCore

extension LoomWallpaperPattern {
    func load(_ next: String, from source: LoomImageSource, size: CGSize, scale: CGFloat, arrived: @escaping () -> Void) -> LoomPixelImage? {
        load(next, pixels: CGSize(width: size.width * scale, height: size.height * scale), start: { done in
            source.loadImage(next, size: size, scale: scale) { image, _ in done(image) }.map { request in { request.cancel() } }
        }, arrived: arrived)
    }
}
