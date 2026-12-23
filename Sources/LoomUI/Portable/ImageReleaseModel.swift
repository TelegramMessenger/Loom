import Foundation

enum LoomImageReleasePlan {
    static func validDelay(_ delay: TimeInterval?) -> TimeInterval? {
        delay.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    static func thumbnailSize(width: Int, height: Int, side: Int) -> (width: Int, height: Int)? {
        guard width > 0, height > 0 else { return nil }
        let factor = min(1, CGFloat(side) / CGFloat(max(width, height)))
        return (max(1, Int((CGFloat(width) * factor).rounded())), max(1, Int((CGFloat(height) * factor).rounded())))
    }

    static func reusingRepeats<Image: AnyObject, Thumbnail>(_ images: [Image], make: (Image) -> Thumbnail) -> [Thumbnail] {
        guard images.count > 1 else { return images.map(make) }
        var made: [ObjectIdentifier: Thumbnail] = [:]
        return images.map { image in
            let identity = ObjectIdentifier(image)
            if let cached = made[identity] { return cached }
            let thumbnail = make(image)
            made[identity] = thumbnail
            return thumbnail
        }
    }
}

struct LoomImageReleaseCycle<Entry> {
    private var generation = 0
    private var pending: [Entry] = []

    mutating func cancel() {
        generation &+= 1
        pending = []
    }

    mutating func start(_ entries: [Entry]) -> Int? {
        generation &+= 1
        pending = entries
        return entries.isEmpty ? nil : generation
    }

    mutating func finish(_ batch: Int, thumbnails: Int, showsImages: Bool) -> [Entry]? {
        guard generation == batch, !showsImages else { return nil }
        let entries = pending
        pending = []
        return entries.count == thumbnails ? entries : nil
    }
}
