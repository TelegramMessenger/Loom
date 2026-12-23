import LoomCore

extension ImageLayer {
    func sourceRasterSpace(_ e: Element, _ source: LoomImageSource) -> LoomColorSpace? {
        LoomRasterSpace.sourceSpace(e, window: rasterSpace, sRGB: LoomRasterSpace.sRGB) {
            source.drawsRowThumbInWindowSpace($0)
        }
    }
}
