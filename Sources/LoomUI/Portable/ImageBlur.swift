import Foundation

enum LoomImageBlur {
    static func kernelSize(radius: Double) -> Int? {
        guard radius.isFinite else { return nil }
        let raw = max(3, (radius * 3 * sqrt(2 * .pi) / 4).rounded())
        guard let k = UInt32(exactly: raw) else { return nil }
        return Int(k | 1)
    }

    static func boxBlurARGB8888(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int = 3) {
        #if DEBUG
        scalarBoxBlur(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: kernel, passes: passes)
        #else
        if kernel <= largestVectorKernel {
            vectorBoxBlur(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: kernel, passes: passes)
        } else {
            scalarBoxBlur(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: kernel, passes: passes)
        }
        #endif
    }

    static let largestVectorKernel = 8191

    static func vectorBoxBlur(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int) {
        guard width > 0, height > 0, bytesPerRow >= width * 4, kernel >= 3, kernel <= largestVectorKernel, passes > 0, pixels.count >= height * bytesPerRow else { return }
        let columns = (width + 3) / 4, groups = (height + 3) / 4
        var image = [Block](repeating: .zero, count: columns * groups * 4)
        for y in 0 ..< height {
            for x in 0 ..< columns {
                let from = y * bytesPerRow + x * 16, count = min(16, width * 4 - x * 16)
                if count == 16 {
                    image[y * columns + x] = Block(pixels[from ..< from + 16])
                } else {
                    for lane in 0 ..< count { image[y * columns + x][lane] = pixels[from + lane] }
                }
            }
        }
        var turned = image
        for _ in 0 ..< passes {
            for alongRows in [true, false] {
                transpose(image, into: &turned, width: alongRows ? columns : groups, height: alongRows ? groups : columns)
                blur(turned, into: &image, lines: alongRows ? width : height, width: alongRows ? groups : columns, kernel: kernel | 1)
            }
        }
        for y in 0 ..< height {
            for x in 0 ..< columns {
                let to = y * bytesPerRow + x * 16, count = min(16, width * 4 - x * 16), block = image[y * columns + x]
                if count == 16 {
                    pixels.replaceSubrange(to ..< to + 16, with: (0 ..< 16).lazy.map { block[$0] })
                } else {
                    for lane in 0 ..< count { pixels[to + lane] = block[lane] }
                }
            }
        }
    }

    @inline(__always) static func rounded(_ sum: SIMD4<UInt32>, _ inverse: Float) -> SIMD4<UInt8> {
        let mean = SIMD4<Float>(SIMD4<Int32>(truncatingIfNeeded: sum)) * inverse + 8_388_608
        return SIMD4(UInt8(truncatingIfNeeded: mean.x.bitPattern), UInt8(truncatingIfNeeded: mean.y.bitPattern), UInt8(truncatingIfNeeded: mean.z.bitPattern), UInt8(truncatingIfNeeded: mean.w.bitPattern))
    }

    private typealias Block = SIMD16<UInt8>

    @inline(__always) private static func block<Scalar>(_ a: SIMD4<Scalar>, _ b: SIMD4<Scalar>, _ c: SIMD4<Scalar>, _ d: SIMD4<Scalar>) -> SIMD16<Scalar> {
        SIMD16(lowHalf: SIMD8(lowHalf: a, highHalf: b), highHalf: SIMD8(lowHalf: c, highHalf: d))
    }

    @inline(__always) private static func wide(_ pixels: Block) -> SIMD16<UInt32> {
        block(SIMD4(truncatingIfNeeded: pixels.lowHalf.lowHalf), SIMD4(truncatingIfNeeded: pixels.lowHalf.highHalf), SIMD4(truncatingIfNeeded: pixels.highHalf.lowHalf), SIMD4(truncatingIfNeeded: pixels.highHalf.highHalf))
    }

    @inline(__always) private static func change(_ entering: SIMD4<UInt8>, _ leaving: SIMD4<UInt8>) -> SIMD4<UInt32> {
        SIMD4(truncatingIfNeeded: SIMD4<Int16>(truncatingIfNeeded: entering) &- SIMD4<Int16>(truncatingIfNeeded: leaving))
    }

    private static func transpose(_ source: [Block], into target: inout [Block], width: Int, height: Int) {
        let tile = 128
        for left in stride(from: 0, to: width, by: tile) {
            for top in stride(from: 0, to: height, by: tile) {
                for x in left ..< min(left + tile, width) {
                    var from = top * 4 * width + x, to = x * 4 * height + top
                    for _ in top ..< min(top + tile, height) {
                        let a = source[from], b = source[from + width], c = source[from + 2 * width], d = source[from + 3 * width]
                        target[to] = block(a.lowHalf.lowHalf, b.lowHalf.lowHalf, c.lowHalf.lowHalf, d.lowHalf.lowHalf)
                        target[to + height] = block(a.lowHalf.highHalf, b.lowHalf.highHalf, c.lowHalf.highHalf, d.lowHalf.highHalf)
                        target[to + 2 * height] = block(a.highHalf.lowHalf, b.highHalf.lowHalf, c.highHalf.lowHalf, d.highHalf.lowHalf)
                        target[to + 3 * height] = block(a.highHalf.highHalf, b.highHalf.highHalf, c.highHalf.highHalf, d.highHalf.highHalf)
                        from += 4 * width
                        to += 1
                    }
                }
            }
        }
    }

    private static func blur(_ source: [Block], into target: inout [Block], lines: Int, width: Int, kernel: Int) {
        let half = kernel / 2, last = lines - 1, reach = min(half, last), inverse = 1 / Float(kernel)
        var sums = (0 ..< width).map { wide(source[$0]) &* UInt32(half + 1) &+ wide(source[last * width + $0]) &* UInt32(half - reach) }
        for line in 0 ..< reach {
            for x in 0 ..< width { sums[x] &+= wide(source[(line + 1) * width + x]) }
        }
        for line in 0 ..< lines {
            let out = line * width, add = min(line + half + 1, last) * width, drop = max(line - half, 0) * width
            for x in 0 ..< width {
                let sum = sums[x], entering = source[add + x], leaving = source[drop + x]
                target[out + x] = block(rounded(sum.lowHalf.lowHalf, inverse), rounded(sum.lowHalf.highHalf, inverse), rounded(sum.highHalf.lowHalf, inverse), rounded(sum.highHalf.highHalf, inverse))
                sums[x] = sum &+ block(change(entering.lowHalf.lowHalf, leaving.lowHalf.lowHalf), change(entering.lowHalf.highHalf, leaving.lowHalf.highHalf), change(entering.highHalf.lowHalf, leaving.highHalf.lowHalf), change(entering.highHalf.highHalf, leaving.highHalf.highHalf))
            }
        }
    }

    static func scalarBoxBlur(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int) {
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
