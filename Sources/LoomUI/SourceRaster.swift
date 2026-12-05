import LoomPlatform
import LoomCore

extension ImageLayer {
    func sourceRasterSpace(_ e: Element, _ source: LoomImageSource) -> LoomCGColorSpace? {
        guard rasterSpace !== LoomRasterSpace.sRGB, LoomRasterSpace.inRowGroup(e), source.drawsRowThumbInWindowSpace(e.style.image) else { return nil }
        return rasterSpace
    }

    static func rasterTag(_ space: LoomCGColorSpace) -> String {
        "|space\(UInt(bitPattern: ObjectIdentifier(space).hashValue))"
    }
}
