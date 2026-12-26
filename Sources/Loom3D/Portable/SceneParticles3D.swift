import LoomSIMD

final class SceneParticles3D {
    private let heights = ParticleHeights3D()
    private var ranks = ParticleRanks3D()

    var bytes: Int { heights.heights.capacity * MemoryLayout<Float>.stride }

    func forEachCard(_ scene: Scene3DModel, _ view: SceneView3D, _ body: (ParticleCard3D, _ isLit: Bool) -> Void) {
        ranks.rank(scene, camera: view.eye, planes: M3D.frustumPlanes(view.viewProj))
        let reach = ranks.collisionReach
        if let reach { _ = heights.update(scene: scene, center: SIMD2(scene.particleCentre.x, scene.particleCentre.z), extent: reach) }
        ranks.forEachSystem(in: scene, heights: reach == nil ? nil : heights) { spec, system in
            let flight = ParticleFlight3D(system, heights: heights, time: scene.time, eye: view.eye, right: view.right, up: view.up)
            for index in 0..<flight.count {
                flight.forEachCard(index) { body($0, spec.lit) }
            }
        }
    }
}
