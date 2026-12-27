import CLoomBridge
import Foundation

enum LoomImageBlur {
    static func kernelSize(radius: Double) -> Int? {
        guard radius.isFinite else { return nil }
        let raw = max(3, (radius * 3 * sqrt(2 * .pi) / 4).rounded())
        guard let k = UInt32(exactly: raw) else { return nil }
        return Int(k | 1)
    }

    static func boxBlurARGB8888(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int = 3) {
        guard width > 0, height > 0, bytesPerRow > 0, kernel >= 3, passes > 0 else { return }
        loom_pixels_box_blur(&pixels, pixels.count, width, height, bytesPerRow, kernel, passes)
    }

    static let largestVectorKernel = 8191

    static func vectorBoxBlur(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int) {
        guard kernel <= largestVectorKernel else { return }
        boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: kernel, passes: passes)
    }

    static func scalarBoxBlur(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int) {
        boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: kernel, passes: passes)
    }

    @inline(__always) static func rounded(_ sum: SIMD4<UInt32>, _ inverse: Float) -> SIMD4<UInt8> {
        let mean = SIMD4<Float>(SIMD4<Int32>(truncatingIfNeeded: sum)) * inverse + 8_388_608
        return SIMD4(UInt8(truncatingIfNeeded: mean.x.bitPattern), UInt8(truncatingIfNeeded: mean.y.bitPattern), UInt8(truncatingIfNeeded: mean.z.bitPattern), UInt8(truncatingIfNeeded: mean.w.bitPattern))
    }
}
