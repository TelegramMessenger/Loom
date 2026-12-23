enum LoomColorPickerDimming {
    static func factor(_ alpha: Double) -> Int {
        let clamped = max(0, min(1, alpha))
        let ia = Int((clamped * 255).rounded())
        return 255 - ia
    }

    static func apply(to pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, factor k: Int) {
        guard width > 0, height > 0, bytesPerRow >= width * 4 else { return }
        let clamped = max(0, min(255, k))
        for row in 0 ..< height {
            let start = row * bytesPerRow
            let end = start + width * 4
            guard end <= pixels.count else { break }
            var i = start
            while i < end {
                pixels[i] = UInt8((Int(pixels[i]) * clamped + 127) / 255)
                pixels[i + 1] = UInt8((Int(pixels[i + 1]) * clamped + 127) / 255)
                pixels[i + 2] = UInt8((Int(pixels[i + 2]) * clamped + 127) / 255)
                i += 4
            }
        }
    }
}
