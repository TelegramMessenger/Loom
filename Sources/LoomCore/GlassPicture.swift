import Foundation

public struct GlassPicture: Hashable {
    public let numbers: [Double]
    public let text: [String]
}

extension MetalGlassPress.State {
    public var pictureNumbers: [Double] {
        let big = bigGlowOpacity > MetalGlassVibrant.visibleGlow ? bigGlowOpacity : 0
        guard glowOpacity > MetalGlassVibrant.visibleGlow else { return [scale, big, big > 0 ? glowLimit : 0, 0, 0, 0, 0, 0] }
        return [scale, big, glowLimit, glowOpacity, glowSize, glowBaseSize, Double(glowCenter.x), Double(glowCenter.y)]
    }
}

extension GlassProgramSegmented {
    public var picture: GlassPicture {
        let rect = state.rect
        let place = [origin.x, origin.y, rect.minX, rect.minY, rect.width, rect.height, state.lensScale.width, state.lensScale.height].map { Double($0) }
        let flags = [state.lifted, state.clonesGrouped, dark, key].map { $0 ? 1.0 : 0 }
        return GlassPicture(numbers: place + flags + [state.p, Double(state.selected), Double(state.pillLayers)] + state.platter.pictureNumbers,
                            text: [layout.size.rawValue] + layout.labels)
    }
}

extension MetalGlassSegmentedLayout {
    public func origin(in host: CGRect) -> CGPoint {
        CGPoint(x: host.minX + ((host.width - controlSize.width) / 2).rounded(), y: host.minY + ((host.height - controlSize.height) / 2).rounded())
    }

    public func pill(at x: CGFloat) -> Int? {
        let reach = size.pillGap / 2
        return pillFrames.firstIndex { x >= $0.minX - reach && x < $0.maxX + reach }
    }
}
