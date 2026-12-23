import Foundation
import LoomCoreAnimationCA

enum LoomImageThumbnails {
    static let side = 24
    static let queue = DispatchQueue(label: "loom.image-thumbnails", qos: .utility)

    static func makeBatch(_ images: [CGImage]) -> [CGImage?] {
        LoomImageReleasePlan.reusingRepeats(images, make: make)
    }

    static func make(_ image: CGImage) -> CGImage? {
        guard let size = LoomImageReleasePlan.thumbnailSize(width: image.width, height: image.height, side: side) else { return nil }
        guard let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return context.makeImage()
    }
}

extension LoomView {
    public static var defaultImageReleaseDelay: TimeInterval? = nil

    var showsImages: Bool { window != nil && !isHiddenOrHasHiddenAncestor }

    var imagesReleased: Bool { renderer.imagesReleased }

    func noteImageVisibility() {
        if showsImages {
            cancelImageRelease()
            if renderer.imagesReleased { restoreImages() }
        } else if window != nil || joinedWindow {
            armImageRelease()
        }
    }

    func rearmImageRelease() {
        if !showsImages { armImageRelease() }
    }

    private func armImageRelease() {
        guard imageReleaseTimer == nil, let delay = LoomImageReleasePlan.validDelay(imageReleaseDelay) else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.imageReleaseTimerFired() }
        RunLoop.main.add(timer, forMode: .common)
        imageReleaseTimer = timer
    }

    private func cancelImageRelease() {
        imageReleaseTimer?.invalidate()
        imageReleaseTimer = nil
        imageRelease.cancel()
    }

    private func imageReleaseTimerFired() {
        imageReleaseTimer = nil
        guard !showsImages, imageReleaseDelay != nil else { return }
        releaseImages()
    }

    private func releaseImages() {
        var shown: [(layer: ImageLayer, image: CGImage)] = []
        forEachImageLayer { layer in
            if let contents = layer.releasableImage { shown.append((layer, contents)) }
        }
        renderer.imagesReleased = true
        guard let generation = imageRelease.start(shown) else { return }
        let images = shown.map(\.image)
        let finish: ([CGImage?]) -> Void = { [weak self] thumbnails in self?.finishImageRelease(generation: generation, thumbnails: thumbnails) }
        LoomImageThumbnails.queue.async {
            let thumbnails = LoomImageThumbnails.makeBatch(images)
            DispatchQueue.main.async { finish(thumbnails) }
        }
    }

    private func finishImageRelease(generation: Int, thumbnails: [CGImage?]) {
        guard let shown = imageRelease.finish(generation, thumbnails: thumbnails.count, showsImages: showsImages) else { return }
        LoomLayerTransaction.still {
            for (entry, thumbnail) in zip(shown, thumbnails) { _ = entry.layer.releaseContents(showing: entry.image, thumbnail: thumbnail) }
        }
    }

    private func restoreImages() {
        renderer.imagesReleased = false
        LoomLayerTransaction.still {
            forEachImageLayer { $0.restoreContents() }
        }
    }

    private func forEachImageLayer(_ body: (ImageLayer) -> Void) {
        guard let root = layer else { return }
        var remaining = [root]
        while let next = remaining.popLast() {
            if let view = (next.delegate as AnyObject?) as? LoomView, view !== self { continue }
            if let image = next as? ImageLayer, image.imageRenderer === renderer { body(image) }
            remaining.append(contentsOf: (next.sublayers ?? []).reversed())
        }
    }
}
