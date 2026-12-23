import Foundation
import LoomCore
import Metal

final class LoomGlassWarmUp {
    static let shared = LoomGlassWarmUp()

    private let lock = NSLock()
    private var warmed = Set<UInt64>()

    func start(_ gpui: LoomGlassGPUI, completion: ((Bool) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let encoded = self.encode(gpui)
            completion?(encoded)
        }
    }

    private func claim(_ device: MTLDevice) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return warmed.insert(device.registryID).inserted
    }

    private func encode(_ gpui: LoomGlassGPUI) -> Bool {
        guard #available(macOS 10.14, *), let device = MTLCreateSystemDefaultDevice(), claim(device) else { return false }
        let side = GlassProgramWarmup.side
        let descriptor = LoomMetalGlassPipelines.surfaceDescriptor(side, side)
        descriptor.storageMode = .private
        guard let frame = device.makeTexture(descriptor: descriptor), let commandBuffer = device.makeCommandQueue()?.makeCommandBuffer(),
              let bytes = GlassProgramWarmup.program().encoded() else { return false }
        let encoded = gpui.warm(Data(bytes), over: frame, commandBuffer: commandBuffer)
        if !encoded { NSLog("Loom glass: the GPUI renderer could not be warmed up") }
        return encoded
    }
}
