@testable import Loom3D
import LoomSIMD

extension RasterCards3D {
    private static let overdraw = 32
    private static let leastArea = 1 << 20

    func addParticles(_ scene: Scene3DModel, _ view: SceneView3D, _ frame: RasterFrame3D, mask: SceneGlyph3D) {
        guard scene.particlesActive else { return particles = nil }
        let shown = particles ?? SceneParticles3D()
        particles = shown
        func look(_ material: UInt8) -> Int {
            var surface = RasterSurface3D(material: material, roughness: 0, metalness: 0)
            surface.receives = false
            return add(surface)
        }
        let lit = look(1), unlit = look(RasterSurface3D.unlit)
        var available = max(Self.leastArea, frame.width * frame.height) * Self.overdraw
        shown.forEachCard(scene, view) { card, isLit in
            let key = Int(card.code)
            guard let glyph = glyph(key, codes: scene.glyphCodes, mask: mask),
                  let quad = RasterCard3D(origin: card.centre + (card.along - card.across) * 0.5, across: card.across, down: -card.along, tint: F4(card.color, 1),
                                          surface: isLit ? lit : unlit, glyph: glyph, glyphShare: card.isNarrow ? ParticleFlight3D.narrowShare : 1,
                                          projection: view.viewProj, half: frame.half) else { return }
            add(quad, key: key, within: &available, size: frame.half * 2)
        }
    }
}
