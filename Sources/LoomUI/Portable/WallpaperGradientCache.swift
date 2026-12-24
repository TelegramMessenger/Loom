import Foundation
import LoomCore

struct LoomWallpaperGradientKey: Hashable {
    let width: Int
    let height: Int
    let colors: [[Float]]
    let from: Int
    let to: Int
    let duration: Double
    let flipVertical: Bool

    init(width: Int, height: Int, colors: [[Float]], from: Int, to: Int, duration: Double, flipVertical: Bool = false) {
        self.width = width
        self.height = height
        self.colors = colors
        self.from = from
        self.to = to
        self.duration = duration
        self.flipVertical = flipVertical
    }
}

enum LoomWallpaperGradientUpdate: Equatable {
    case ignore
    case animate(size: CGSize, from: Int, to: Int, duration: Double)
    case still(size: CGSize, phase: Int)
}

enum LoomWallpaperGradientPlan {
    static let morphCacheLimit = 8

    static func update(bounds: CGSize, rgb: [[Float]], phase: Int, duration: Double,
                       currentColors: [[Float]], currentSize: CGSize, currentPhase: Int?) -> LoomWallpaperGradientUpdate {
        let size = LoomWallpaperGradient.imageSize(bounds)
        guard size.width > 0, size.height > 0 else { return .ignore }
        let sameColors = rgb == currentColors
        let sameSize = size == currentSize
        if sameColors, sameSize, currentPhase == phase { return .ignore }
        if let previous = currentPhase, sameColors, sameSize, duration > 0.001 {
            return .animate(size: size, from: previous, to: phase, duration: duration)
        }
        return .still(size: size, phase: phase)
    }

    static func morphFrames<Image>(from start: [CGPoint], to end: [CGPoint], duration: Double,
                                   make: ([CGPoint]) -> Image?) -> [Image] {
        let steps = LoomWallpaperGradient.morphSteps(duration: duration)
        var images: [Image] = []
        images.reserveCapacity(steps.count)
        var previousStep: CGFloat?
        for stepT in steps {
            if stepT == previousStep, let previous = images.last {
                images.append(previous)
                continue
            }
            let morphed = LoomWallpaperGradient.morphedPositions(from: start, to: end, step: stepT)
            if let image = make(morphed) {
                images.append(image)
                previousStep = stepT
            }
        }
        return images
    }
}

final class LoomWallpaperMorphCache<Image> {
    private var entries: [LoomWallpaperGradientKey: [Image]] = [:]
    let limit: Int

    init(limit: Int = LoomWallpaperGradientPlan.morphCacheLimit) {
        self.limit = max(1, limit)
    }

    var count: Int { entries.count }

    func get(_ key: LoomWallpaperGradientKey, make: () -> [Image]) -> [Image] {
        if let hit = entries[key] { return hit }
        let made = make()
        if entries.count >= limit { entries.removeAll() }
        entries[key] = made
        return made
    }

    func removeAll() {
        entries.removeAll()
    }
}
