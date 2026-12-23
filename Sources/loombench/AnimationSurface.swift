import Foundation
import Metal
import QuartzCore

private struct SurfaceError: LocalizedError, CustomStringConvertible {
    let description: String
    var errorDescription: String? { description }
    init(_ description: String) { self.description = description }
}

@available(macOS 10.15, *)
final class AnimationSurface {
    let root = CALayer()
    private let texture: MTLTexture
    private let queue: MTLCommandQueue
    private let renderer: CARenderer
    private let clearPass = MTLRenderPassDescriptor()
    private var hasFrame = false
    var deviceID: UInt64 { texture.device.registryID }

    static func makeLayer() -> CALayer { CALayer() }

    init(width: Int, height: Int) throws {
        guard (1...16384).contains(width), (1...16384).contains(height) else {
            throw SurfaceError("Invalid Metal surface size \(width) × \(height)")
        }
        guard let device = MTLCreateSystemDefaultDevice() else { throw SurfaceError("Animation rendering requires a Metal device") }
        guard let queue = device.makeCommandQueue() else { throw SurfaceError("Could not create the Metal command queue") }
        self.queue = queue
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw SurfaceError("Could not allocate the \(width) × \(height) Metal texture")
        }
        self.texture = texture
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { throw SurfaceError("Could not create the sRGB color space") }
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: colorSpace, kCARendererMetalCommandQueue: queue])
        root.anchorPoint = .zero
        root.frame = CGRect(x: 0, y: 0, width: width, height: height)
        renderer.layer = root
        renderer.bounds = root.bounds
        clearPass.colorAttachments[0].texture = texture
        clearPass.colorAttachments[0].loadAction = .clear
        clearPass.colorAttachments[0].storeAction = .store
        clearPass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    }

    func render() throws {
        hasFrame = false
        guard let clear = queue.makeCommandBuffer(), let encoder = clear.makeRenderCommandEncoder(descriptor: clearPass) else {
            throw SurfaceError("Could not encode the Metal surface clear")
        }
        encoder.endEncoding()
        clear.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(root.bounds)
        renderer.render()
        renderer.endFrame()
        guard let barrier = queue.makeCommandBuffer() else { throw SurfaceError("Could not create the Metal frame barrier") }
        barrier.commit()
        barrier.waitUntilCompleted()
        try check(clear, "Surface clear")
        try check(barrier, "Frame barrier")
        hasFrame = true
    }

    func pixels() throws -> [UInt8] {
        guard hasFrame else { throw SurfaceError("No completed animation frame to read") }
        if texture.storageMode == .managed {
            guard let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else {
                throw SurfaceError("Could not encode the Metal texture synchronization")
            }
            blit.synchronize(resource: texture)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            try check(buffer, "Texture synchronization")
        }
        let stride = texture.width * 4
        var bytes = [UInt8](repeating: 0, count: stride * texture.height)
        texture.getBytes(&bytes, bytesPerRow: stride, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func check(_ buffer: MTLCommandBuffer, _ operation: String) throws {
        guard buffer.status == .completed else {
            throw SurfaceError("\(operation) failed: \(buffer.error?.localizedDescription ?? "Metal status \(buffer.status.rawValue)")")
        }
    }
}
