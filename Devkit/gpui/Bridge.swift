import Foundation
import Metal

@objc(LoomGPUIMetal)
final class MetalBridge: ValueTransformer {
    private static var angles = [Float]()
    private static var bytes = [UInt8]()
    private static let lock = NSLock()

    override func transformedValue(_ value: Any?) -> Any? {
        if let input = value as? [Any], let operation = input.first as? String {
            guard operation == "ringBGRA" else {
                if operation == "glass" || operation == "glassWarm" { return glass(input, warming: operation == "glassWarm") }
#if DEBUG
                return BridgeV2.transform(operation, input)
#else
                return nil
#endif
            }
            if input.count == 1 { return true }
            guard input.count == 2 else { return nil }
            return ring(input[1]) { index, rgba in
                let i = Int(index) * 4
                let alpha = rgba & 255
                func premultiplied(_ component: UInt32) -> UInt8 {
                    UInt8(((component & 255) * alpha + 127) / 255)
                }
                MetalBridge.bytes[i] = premultiplied(rgba >> 8)
                MetalBridge.bytes[i + 1] = premultiplied(rgba >> 16)
                MetalBridge.bytes[i + 2] = premultiplied(rgba >> 24)
                MetalBridge.bytes[i + 3] = UInt8(alpha)
            }
        }
        return ring(value) { index, rgba in
            let i = Int(index) * 4
            MetalBridge.bytes[i] = UInt8(truncatingIfNeeded: rgba >> 24)
            MetalBridge.bytes[i + 1] = UInt8(truncatingIfNeeded: rgba >> 16)
            MetalBridge.bytes[i + 2] = UInt8(truncatingIfNeeded: rgba >> 8)
            MetalBridge.bytes[i + 3] = UInt8(truncatingIfNeeded: rgba)
        }
    }

    private func glass(_ input: [Any], warming: Bool) -> Bool {
        if input.count == 1 { return MTLCreateSystemDefaultDevice() != nil }
        guard warming || Thread.isMainThread, input.count == 4, let commands = input[1] as? MTLCommandBuffer,
              let frame = input[2] as? MTLTexture, let program = input[3] as? Data else { return false }
        return withExtendedLifetime((commands, frame)) {
            let submit = warming ? loom_gpui_glass_warm_submit : loom_gpui_glass_submit
            return submit(UInt(bitPattern: ObjectIdentifier(commands)), UInt(bitPattern: ObjectIdentifier(frame)), program as CFData)
        }
    }

    private func ring(_ value: Any?, pixel: @convention(c) (UInt32, UInt32) -> Void) -> Data? {
        guard let input = value as? [Double], (5...261).contains(input.count), input.count % 2 == 1,
              let side = UInt32(exactly: input[0]), (1...1024).contains(side),
              let top = UInt32(exactly: input[3]), let bottom = UInt32(exactly: input[4]) else { return nil }
        Self.lock.lock()
        defer { Self.bytes = []; Self.angles = []; Self.lock.unlock() }
        Self.angles = input.dropFirst(5).map(Float.init)
        Self.bytes = Array(repeating: 0, count: Int(side * side * 4))
        let ok = loom_gpui_v1(side, Float(input[1]), Float(input[2]), top, bottom, UInt32(Self.angles.count / 2), {
            MetalBridge.angles[Int($0)]
        }, pixel)
        return ok ? Data(Self.bytes) : nil
    }
}
