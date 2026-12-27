import CLoomBridge
import Foundation
import LoomBridge
import LoomSIMD

struct ParticleCard3D {
    var centre: F3
    var across: F3
    var along: F3
    var color: F3
    var code: UInt8
    var isNarrow: Bool
}

final class ParticleFlight3D {
    static let narrowShare: Float = 0.35
    private static let cardBytes = 12 * MemoryLayout<Float>.size + 2
    private var time: Double = 0
    private var view = [Float](repeating: 0, count: 9)
    private var systems: [Float] = []
    private var codes: [UInt32] = []
    private var cards: [UInt8] = []
    private var remaining = 0

    var bytes: Int {
        view.capacity * MemoryLayout<Float>.stride + systems.capacity * MemoryLayout<Float>.stride + codes.capacity * MemoryLayout<UInt32>.stride + cards.capacity
    }

    func begin(time: Double, eye: F3, right: F3, up: F3) {
        self.time = time
        for axis in 0..<3 {
            view[axis] = eye[axis]
            view[3 + axis] = right[axis]
            view[6 + axis] = up[axis]
        }
        systems.removeAll(keepingCapacity: true)
        codes.removeAll(keepingCapacity: true)
        remaining = ParticlesSpec3D.maxCount
    }

    func append(_ system: ParticlesGPU) {
        let count = min(UInt32(remaining), system.counts.y)
        guard count > 0, codes.count < ParticlesSpec3D.maxSystems * 12 else { return }
        remaining -= Int(count)
        for vector in [system.box, system.boxSize, system.velocityLow, system.velocityHigh, system.accel, system.life,
                       system.size, system.colorStart, system.colorEnd, system.spin, system.grid, system.wind] {
            for lane in 0..<4 { systems.append(vector[lane]) }
        }
        let counts = SIMD4(system.counts.x, count, system.counts.z, system.counts.w)
        for vector in [system.codes, system.splashCodes, counts] {
            for lane in 0..<4 { codes.append(vector[lane]) }
        }
    }

    func forEachCard(heights: ParticleHeights3D?, _ body: (ParticleCard3D, _ isLit: Bool) -> Void) {
        guard !codes.isEmpty else { return }
        let samples = heights?.heights ?? []
        let answer = loom_particle_cards(time, view, view.count, systems, systems.count, codes, codes.count, samples, samples.count)
        guard read(answer) else { return }
        Self.readCards(cards, answer.length, body)
    }

    @inline(never)
    private func read(_ answer: LoomBridgeAnswer) -> Bool {
        guard let kept = try? LoomBridgeObject(answer), answer.length % Self.cardBytes == 0,
              answer.length <= ParticlesSpec3D.maxCount * 4 * Self.cardBytes else { return false }
        if cards.count < answer.length { cards = [UInt8](repeating: 0, count: answer.length) }
        return kept.use({ loom_bridge_read($0, &cards, answer.length) })
    }

    @inline(__always)
    private static func readCards(_ bytes: [UInt8], _ length: Int, _ body: (ParticleCard3D, Bool) -> Void) {
        func word(_ index: Int) -> UInt32 {
            let low = UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8
            let high = UInt32(bytes[index + 2]) | UInt32(bytes[index + 3]) << 8
            return low | high << 16
        }
        func vector(_ index: Int) -> F3 {
            F3(Float(bitPattern: word(index)), Float(bitPattern: word(index + 4)), Float(bitPattern: word(index + 8)))
        }
        for i in stride(from: 0, to: length, by: cardBytes) {
            let flags = bytes[i + 49]
            let card = ParticleCard3D(centre: vector(i), across: vector(i + 12), along: vector(i + 24), color: vector(i + 36),
                                      code: bytes[i + 48], isNarrow: flags & 1 != 0)
            body(card, flags & 2 != 0)
        }
    }
}
