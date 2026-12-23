import Foundation
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

enum LoomImageThumbnails {
    static let side = 24
    static let queue = DispatchQueue(label: "loom.image-thumbnails", qos: .utility)

    static func makeBatch(_ images: [CGImage]) -> [CGImage?] {
        guard images.count > 1 else { return images.map(make) }
        var thumbnails: [ObjectIdentifier: CGImage?] = [:]
        return images.map { image in
            let identity = ObjectIdentifier(image)
            if let cached = thumbnails[identity] { return cached }
            let thumbnail = make(image)
            thumbnails[identity] = .some(thumbnail)
            return thumbnail
        }
    }

    static func make(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        let factor = Swift.min(1, CGFloat(side) / CGFloat(Swift.max(width, height)))
        let w = Swift.max(1, Int((CGFloat(width) * factor).rounded()))
        let h = Swift.max(1, Int((CGFloat(height) * factor).rounded()))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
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
        guard imageReleaseTimer == nil, let delay = imageReleaseDelay, delay.isFinite, delay >= 0 else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.imageReleaseTimerFired() }
        RunLoop.main.add(timer, forMode: .common)
        imageReleaseTimer = timer
    }

    private func cancelImageRelease() {
        imageReleaseTimer?.invalidate()
        imageReleaseTimer = nil
        imageReleaseGeneration &+= 1
        pendingImageRelease = []
    }

    private func imageReleaseTimerFired() {
        imageReleaseTimer = nil
        guard !showsImages, imageReleaseDelay != nil else { return }
        releaseImages()
    }

    private func releaseImages() {
        var shown: [(layer: ImageLayer, image: CGImage)] = []
        forEachOwnImageLayer { image in
            if let contents = image.releasableImage { shown.append((image, contents)) }
        }
        renderer.imagesReleased = true
        imageReleaseGeneration &+= 1
        pendingImageRelease = shown
        guard !shown.isEmpty else { return }
        let generation = imageReleaseGeneration
        let images = shown.map(\.image)
        let finish: ([CGImage?]) -> Void = { [weak self] thumbnails in self?.finishImageRelease(generation: generation, thumbnails: thumbnails) }
        LoomImageThumbnails.queue.async {
            let thumbnails = LoomImageThumbnails.makeBatch(images)
            DispatchQueue.main.async { finish(thumbnails) }
        }
    }

    private func finishImageRelease(generation: Int, thumbnails: [CGImage?]) {
        guard imageReleaseGeneration == generation, !showsImages else { return }
        let shown = pendingImageRelease
        pendingImageRelease = []
        guard shown.count == thumbnails.count else { return }
        LoomLayerTransaction.begin(animated: false)
        for (entry, thumbnail) in zip(shown, thumbnails) { _ = entry.layer.releaseContents(showing: entry.image, thumbnail: thumbnail) }
        LoomLayerTransaction.commit()
    }

    private func restoreImages() {
        renderer.imagesReleased = false
        LoomLayerTransaction.begin(animated: false)
        forEachOwnImageLayer { image in
            if image.released { image.restoreContents() }
        }
        LoomLayerTransaction.commit()
    }

    private func forEachOwnImageLayer(_ visit: (ImageLayer) -> Void) {
        guard let root = layer else { return }
        var pending = [root]
        while let next = pending.popLast() {
            if let view = (next.delegate as AnyObject?) as? LoomView, view !== self { continue }
            if let image = next as? ImageLayer, image.imageRenderer === renderer { visit(image) }
            pending += (next.sublayers ?? []).reversed()
        }
    }
}
