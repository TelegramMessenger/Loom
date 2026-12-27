import LoomSIMD

final class SceneParticles3D {
    private let heights = ParticleHeights3D()
    private var ranks = ParticleRanks3D()
    private let step = ParticleFlight3D()

    var bytes: Int { heights.heights.capacity * MemoryLayout<Float>.stride + step.bytes }

    func forEachCard(_ scene: Scene3DModel, _ view: SceneView3D, _ body: (ParticleCard3D, _ isLit: Bool) -> Void) {
        ranks.rank(scene, camera: view.eye, planes: M3D.frustumPlanes(view.viewProj))
        let reach = ranks.collisionReach
        if let reach { _ = heights.update(scene: scene, center: SIMD2(scene.particleCentre.x, scene.particleCentre.z), extent: reach) }
        let grid = reach == nil ? nil : heights
        step.begin(time: scene.time, eye: view.eye, right: view.right, up: view.up)
        ranks.forEachSystem(in: scene, heights: grid) { _, system in step.append(system) }
        step.forEachCard(heights: grid, body)
    }
}
