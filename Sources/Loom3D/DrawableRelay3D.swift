import Foundation
import Metal
import QuartzCore

final class DrawableRelay3D {
    enum Take {
        case ready(CAMetalDrawable)
        case fetching
        case none
    }

    static let patience: TimeInterval = 0.0015

    private let condition = NSCondition()
    private var ready: CAMetalDrawable?
    private var fetching = false
    private var generation = 0
    private let queue = DispatchQueue(label: "loom.3d.drawables", qos: .userInteractive)

    var holdsDrawable: Bool {
        condition.lock()
        defer { condition.unlock() }
        return ready != nil
    }

    func take(_ layer: CAMetalLayer, patience: TimeInterval) -> Take {
        let width = Int(layer.drawableSize.width), height = Int(layer.drawableSize.height)
        let framebufferOnly = layer.framebufferOnly
        condition.lock()
        if fetching, ready == nil, patience > 0 {
            let deadline = Date(timeIntervalSinceNow: patience)
            while fetching, ready == nil, condition.wait(until: deadline) {}
        }
        let drawable = ready
        ready = nil
        let busy = fetching
        condition.unlock()
        if let drawable, drawable.texture.width == width, drawable.texture.height == height, drawable.texture.isFramebufferOnly == framebufferOnly {
            return .ready(drawable)
        }
        return busy ? .fetching : .none
    }

    func prefetch(_ layer: CAMetalLayer) {
        condition.lock()
        guard !fetching, ready == nil else { condition.unlock(); return }
        fetching = true
        let issued = generation
        condition.unlock()
        queue.async { [weak self] in
            let drawable = layer.nextDrawable()
            guard let self else { return }
            self.condition.lock()
            self.fetching = false
            if issued == self.generation { self.ready = drawable }
            self.condition.broadcast()
            self.condition.unlock()
        }
    }

    func reset() {
        condition.lock()
        ready = nil
        generation += 1
        condition.unlock()
    }
}
