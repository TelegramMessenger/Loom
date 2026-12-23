import Foundation

enum LoomImageBlur {
    static func kernelSize(radius: Double) -> Int? {
        guard radius.isFinite else { return nil }
        let raw = max(3, (radius * 3 * sqrt(2 * .pi) / 4).rounded())
        guard let k = UInt32(exactly: raw) else { return nil }
        return Int(k | 1)
    }

    static func boxBlurARGB8888(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int = 3) {
        guard width > 0, height > 0, bytesPerRow >= width * 4, kernel >= 3, passes > 0, pixels.count >= height * bytesPerRow else { return }
        let k = kernel | 1
        let half = k / 2
        var temp = pixels
        for _ in 0 ..< passes {
            for y in 0 ..< height {
                let rowBase = y * bytesPerRow
                let lastX = width - 1
                let left0 = Int(pixels[rowBase])
                let left1 = Int(pixels[rowBase + 1])
                let left2 = Int(pixels[rowBase + 2])
                let left3 = Int(pixels[rowBase + 3])
                var s0 = left0 * (half + 1)
                var s1 = left1 * (half + 1)
                var s2 = left2 * (half + 1)
                var s3 = left3 * (half + 1)
                if lastX > 0 {
                    let upper = min(half, lastX)
                    for dx in 1 ... upper {
                        let idx = rowBase + dx * 4
                        s0 += Int(pixels[idx])
                        s1 += Int(pixels[idx + 1])
                        s2 += Int(pixels[idx + 2])
                        s3 += Int(pixels[idx + 3])
                    }
                }
                if half > lastX {
                    let repeatRight = half - lastX
                    let rightIdx = rowBase + lastX * 4
                    s0 += Int(pixels[rightIdx]) * repeatRight
                    s1 += Int(pixels[rightIdx + 1]) * repeatRight
                    s2 += Int(pixels[rightIdx + 2]) * repeatRight
                    s3 += Int(pixels[rightIdx + 3]) * repeatRight
                }
                for x in 0 ..< width {
                    let outIdx = rowBase + x * 4
                    temp[outIdx] = UInt8((s0 + half) / k)
                    temp[outIdx + 1] = UInt8((s1 + half) / k)
                    temp[outIdx + 2] = UInt8((s2 + half) / k)
                    temp[outIdx + 3] = UInt8((s3 + half) / k)
                    if x + 1 < width {
                        let addIdx = rowBase + min(x + half + 1, lastX) * 4
                        let subIdx = rowBase + max(x - half, 0) * 4
                        s0 += Int(pixels[addIdx]) - Int(pixels[subIdx])
                        s1 += Int(pixels[addIdx + 1]) - Int(pixels[subIdx + 1])
                        s2 += Int(pixels[addIdx + 2]) - Int(pixels[subIdx + 2])
                        s3 += Int(pixels[addIdx + 3]) - Int(pixels[subIdx + 3])
                    }
                }
            }
            for x in 0 ..< width {
                let colOffset = x * 4
                let lastY = height - 1
                var s0 = Int(temp[colOffset]) * (half + 1)
                var s1 = Int(temp[colOffset + 1]) * (half + 1)
                var s2 = Int(temp[colOffset + 2]) * (half + 1)
                var s3 = Int(temp[colOffset + 3]) * (half + 1)
                if lastY > 0 {
                    let upper = min(half, lastY)
                    for dy in 1 ... upper {
                        let idx = dy * bytesPerRow + colOffset
                        s0 += Int(temp[idx])
                        s1 += Int(temp[idx + 1])
                        s2 += Int(temp[idx + 2])
                        s3 += Int(temp[idx + 3])
                    }
                }
                if half > lastY {
                    let repeatBottom = half - lastY
                    let bottomIdx = lastY * bytesPerRow + colOffset
                    s0 += Int(temp[bottomIdx]) * repeatBottom
                    s1 += Int(temp[bottomIdx + 1]) * repeatBottom
                    s2 += Int(temp[bottomIdx + 2]) * repeatBottom
                    s3 += Int(temp[bottomIdx + 3]) * repeatBottom
                }
                for y in 0 ..< height {
                    let outIdx = y * bytesPerRow + colOffset
                    pixels[outIdx] = UInt8((s0 + half) / k)
                    pixels[outIdx + 1] = UInt8((s1 + half) / k)
                    pixels[outIdx + 2] = UInt8((s2 + half) / k)
                    pixels[outIdx + 3] = UInt8((s3 + half) / k)
                    if y + 1 < height {
                        let addIdx = min(y + half + 1, lastY) * bytesPerRow + colOffset
                        let subIdx = max(y - half, 0) * bytesPerRow + colOffset
                        s0 += Int(temp[addIdx]) - Int(temp[subIdx])
                        s1 += Int(temp[addIdx + 1]) - Int(temp[subIdx + 1])
                        s2 += Int(temp[addIdx + 2]) - Int(temp[subIdx + 2])
                        s3 += Int(temp[addIdx + 3]) - Int(temp[subIdx + 3])
                    }
                }
            }
        }
    }
}
