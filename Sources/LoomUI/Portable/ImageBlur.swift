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
        let channelCount = width * 4
        let lastX = width - 1
        let lastY = height - 1
        var temp = pixels
        var colSums = [Int](repeating: 0, count: channelCount)
        for _ in 0 ..< passes {
            for y in 0 ..< height {
                let rowBase = y * bytesPerRow
                var s0 = Int(pixels[rowBase]) * (half + 1)
                var s1 = Int(pixels[rowBase + 1]) * (half + 1)
                var s2 = Int(pixels[rowBase + 2]) * (half + 1)
                var s3 = Int(pixels[rowBase + 3]) * (half + 1)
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
            for c in 0 ..< channelCount {
                colSums[c] = Int(temp[c]) * (half + 1)
            }
            if lastY > 0 {
                let upper = min(half, lastY)
                for dy in 1 ... upper {
                    let rowBase = dy * bytesPerRow
                    for c in 0 ..< channelCount {
                        colSums[c] += Int(temp[rowBase + c])
                    }
                }
            }
            if half > lastY {
                let repeatBottom = half - lastY
                let bottomBase = lastY * bytesPerRow
                for c in 0 ..< channelCount {
                    colSums[c] += Int(temp[bottomBase + c]) * repeatBottom
                }
            }
            for y in 0 ..< height {
                let outBase = y * bytesPerRow
                for c in 0 ..< channelCount {
                    pixels[outBase + c] = UInt8((colSums[c] + half) / k)
                }
                if y + 1 < height {
                    let addBase = min(y + half + 1, lastY) * bytesPerRow
                    let subBase = max(y - half, 0) * bytesPerRow
                    for c in 0 ..< channelCount {
                        colSums[c] += Int(temp[addBase + c]) - Int(temp[subBase + c])
                    }
                }
            }
        }
    }
}
