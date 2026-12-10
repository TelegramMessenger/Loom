import LoomPlatform

enum LoomImageThumbnails {
    static let side = 24
    static let queue = DispatchQueue(label: "loom.image-thumbnails", qos: .utility)

    static func makeBatch(_ images: [LoomCGImage]) -> [LoomCGImage?] {
        guard images.count > 1 else { return images.map(make) }
        var thumbnails: [ObjectIdentifier: LoomCGImage?] = [:]
        return images.map { image in
            let identity = ObjectIdentifier(image)
            if let cached = thumbnails[identity] { return cached }
            let thumbnail = make(image)
            thumbnails[identity] = .some(thumbnail)
            return thumbnail
        }
    }

    static func make(_ image: LoomCGImage) -> LoomCGImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        let factor = Swift.min(1, CGFloat(side) / CGFloat(Swift.max(width, height)))
        let w = Swift.max(1, Int((CGFloat(width) * factor).rounded()))
        let h = Swift.max(1, Int((CGFloat(height) * factor).rounded()))
        guard let context = LoomCGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB,
                                      bitmapInfo: LoomCGImageAlphaInfo.premultipliedFirst.rawValue | LoomCGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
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
        var shown: [(layer: ImageLayer, image: LoomCGImage)] = []
        if let root = layer { collectReleasableImages(root, into: &shown) }
        renderer.imagesReleased = true
        imageReleaseGeneration &+= 1
        pendingImageRelease = shown
        guard !shown.isEmpty else { return }
        let generation = imageReleaseGeneration
        let images = shown.map(\.image)
        let finish: ([LoomCGImage?]) -> Void = { [weak self] thumbnails in self?.finishImageRelease(generation: generation, thumbnails: thumbnails) }
        LoomImageThumbnails.queue.async {
            let thumbnails = LoomImageThumbnails.makeBatch(images)
            DispatchQueue.main.async { finish(thumbnails) }
        }
    }

    private func finishImageRelease(generation: Int, thumbnails: [LoomCGImage?]) {
        guard imageReleaseGeneration == generation, !showsImages else { return }
        let shown = pendingImageRelease
        pendingImageRelease = []
        guard shown.count == thumbnails.count else { return }
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        for (entry, thumbnail) in zip(shown, thumbnails) { _ = entry.layer.releaseContents(showing: entry.image, thumbnail: thumbnail) }
        LoomCATransaction.commit()
    }

    private func restoreImages() {
        renderer.imagesReleased = false
        guard let root = layer else { return }
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        restoreReleasedImages(root)
        LoomCATransaction.commit()
    }

    private func collectReleasableImages(_ layer: LoomCALayer, into shown: inout [(layer: ImageLayer, image: LoomCGImage)]) {
        if let view = (layer.delegate as AnyObject?) as? LoomView, view !== self { return }
        if let image = layer as? ImageLayer, image.imageRenderer === renderer, let contents = image.releasableImage { shown.append((image, contents)) }
        layer.sublayers?.forEach { collectReleasableImages($0, into: &shown) }
    }

    private func restoreReleasedImages(_ layer: LoomCALayer) {
        if let view = (layer.delegate as AnyObject?) as? LoomView, view !== self { return }
        if let image = layer as? ImageLayer, image.imageRenderer === renderer, image.released { image.restoreContents() }
        layer.sublayers?.forEach { restoreReleasedImages($0) }
    }
}
