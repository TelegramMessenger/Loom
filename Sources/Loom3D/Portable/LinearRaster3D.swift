import LoomSIMD

extension RasterFrame3D {
    mutating func addLinear(_ scene: Scene3DModel, _ view: SceneView3D) {
        gloss = RasterGlossLight3D(SceneLights3D(scene.authoredNodes), eye: view.eye)
        let planes = M3D.frustumPlanes(view.viewProj)
        for n in scene.nodes where n.hasBounds && n.visible && n.shown && n.lo.x <= n.hi.x && M3D.boxVisible(planes, n.lo, n.hi, margin: 0) {
            if n.kind == .model {
                addLinearModel(n, view, time: scene.time)
            } else if n.kind == .mesh || n.kind == .voxels, let mesh = n.deformedMesh ?? n.mesh, mesh.geometry == .ordinary, let data = mesh.data {
                addLinear(data, n, view, time: scene.time)
            }
        }
    }

    private mutating func open(_ n: Node3D, _ gloss: Gloss3D, own: RasterTexture3D?, triangles: Int, _ view: SceneView3D, time: Double) -> RasterSurface3D? {
        let pictures = n.materialInputs as? ScenePictures3D
        let texture = gloss.texture.isEmpty ? own?.sampler : pictures?.sampler(0, decodes: true)
        let glow = gloss.emissive.isEmpty ? nil : pictures?.sampler(gloss.texture.isEmpty ? 0 : 1, decodes: false)
        guard gloss.texture.isEmpty || texture != nil, gloss.emissive.isEmpty || glow != nil, triangles <= view.triangles - drawnTriangles else { return nil }
        drawnTriangles += triangles
        let surface = RasterGloss3D(gloss, texture: texture, glow: glow, time: time)
        self.gloss?.surfaces.append(surface)
        return RasterSurface3D(material: surface.isPlain ? RasterSurface3D.unlit : 2, roughness: 0, metalness: 0)
    }

    private mutating func addLinear(_ data: MeshData, _ n: Node3D, _ view: SceneView3D, time: Double) {
        guard let surface = open(n, n.gloss ?? .plain(n), own: nil, triangles: data.triangles, view, time: time) else { return }
        let base = vertices.count, tint = SceneLight3D.linear(n.color), place = RasterPlace3D(n.instance, view, half: half)
        for v in data.vertices {
            let color = SceneLight3D.color(SIMD4(truncatingIfNeeded: SIMD4(v.color, v.color >> 8, v.color >> 16, v.color >> 24)))
            vertices.append(place.vertex(v.position, MeshEntry.unpackedNormal(v.normal), color * tint, SIMD2(v.x + 0.5, 0.5 - v.z)))
        }
        add(data.indices[...], base: base, surface)
    }

    private mutating func addLinearModel(_ n: Node3D, _ view: SceneView3D, time: Double) {
        guard let asset = n.modelAsset, n.partName.isEmpty || n.modelPart != nil else { return }
        let pieces = n.modelPart?.pieces ?? asset.submeshes.indices.map { Model3DPart.Piece(submesh: $0, indexStart: 0, indexCount: -1) }
        let place = RasterPlace3D(n.instance, view, half: half)
        for piece in pieces where asset.submeshes.indices.contains(piece.submesh) {
            let submesh = asset.submeshes[piece.submesh], end = piece.indexCount < 0 ? submesh.indices.count : piece.indexStart + piece.indexCount
            guard !n.hiddenSubmeshes.contains(ObjectIdentifier(submesh)), piece.indexStart >= 0, piece.indexStart < end, end <= submesh.indices.count else { continue }
            let material = asset.material(at: submesh.materialIndex)
            let own = asset.textures.indices.contains(material.textureIndex) ? RasterTexture3D.of(asset.textures[material.textureIndex]) : nil
            guard var surface = open(n, .surface(n, material), own: own, triangles: (end - piece.indexStart) / 3, view, time: time) else { continue }
            (surface.culls, surface.flipsBack) = (!material.isDoubleSided, material.isDoubleSided)
            let base = vertices.count, tint = SceneLight3D.linear(SceneColor3D.multiplied(material.packedColor, n.color))
            for v in submesh.vertices { vertices.append(place.vertex(F3(v.px, v.py, v.pz), F3(v.nx, v.ny, v.nz), tint, SIMD2(v.u, v.v))) }
            add(submesh.indices[piece.indexStart..<end], base: base, surface)
        }
    }
}

private struct RasterPlace3D {
    let instance: M4
    let whole: M4
    let turn: (F3, F3, F3)
    let half: SIMD2<Float>

    init(_ instance: M4, _ view: SceneView3D, half: SIMD2<Float>) {
        (self.instance, self.half) = (instance, half)
        (whole, turn) = (view.viewProj * instance, RasterFrame3D.normals(instance))
    }

    func vertex(_ place: F3, _ normal: F3, _ color: F4, _ uv: SIMD2<Float>) -> RasterVertex3D {
        let clip = whole * F4(place, 1), world = instance * F4(place, 1)
        return RasterVertex3D(clip: clip, world: F3(world.x, world.y, world.z), normal: turn.0 * normal.x + turn.1 * normal.y + turn.2 * normal.z, color: color, uv: uv, half: half)
    }
}
