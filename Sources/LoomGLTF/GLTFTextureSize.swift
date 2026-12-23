/// Which pictures a model may bring as textures, and the size they are decoded to.
enum GLTFTextureSize {
    static let allowedTypes: Set<String> = ["public.png", "public.jpeg", "org.webmproject.webp"]
    static let maxSide = 16384

    static func accepts(width: Int, height: Int, maxPixels: Int) -> Bool {
        (1 ... maxSide).contains(width) && (1 ... maxSide).contains(height) && width * height <= maxPixels
    }

    /// Keeps the shape and never enlarges. A side has at least one pixel.
    static func fitted(width: Int, height: Int, maxDimension: Int) -> (width: Int, height: Int) {
        let scale = min(1, Double(maxDimension) / Double(max(width, height)))
        func side(_ value: Int) -> Int { max(1, min(maxDimension, Int((Double(value) * scale).rounded()))) }
        return (side(width), side(height))
    }
}
