import CLoomBridge
import LoomGame

public struct LoomAsepriteCompositedFrame: Equatable {
    public let duration: Int
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]
}

public struct LoomAsepriteSpriteBuild: Equatable {
    public let sheet: LoomSpriteSheet
    public let art: LoomPixelArt
}

extension LoomAsepriteDocument {
    public func compositedFrames() throws -> [LoomAsepriteCompositedFrame] {
        try LoomAsepriteReply.frames(of: self, withExtendedLifetime(source.held) { loom_aseprite_frames(source.bytes, source.bytes.count, source.held?.id ?? 0) })
    }

    public func makeSpriteSheet(named: String, columns: Int? = nil, margin: Int = 0, spacing: Int = 0, frameWidth: Int? = nil, frameHeight: Int? = nil) throws -> LoomAsepriteSpriteBuild {
        let fw = frameWidth ?? width, fh = frameHeight ?? height
        guard fw >= 1, fh >= 1, fw <= LoomPixelArt.maxSide, fh <= LoomPixelArt.maxSide else {
            throw LoomAsepriteError("aseprite frame [\(fw), \(fh)] is too large for pixel art (limit \(LoomPixelArt.maxSide))")
        }
        let numbers = [columns.map { UInt64(clamping: $0) } ?? .max, UInt64(bitPattern: Int64(margin)), UInt64(bitPattern: Int64(spacing)), UInt64(fw), UInt64(fh)]
        var reply = try LoomAsepriteReply(withExtendedLifetime(source.held) { loom_aseprite_sheet(source.bytes, source.bytes.count, source.held?.id ?? 0, numbers, numbers.count) })
        return try reply.sprite(named: named)
    }
}
