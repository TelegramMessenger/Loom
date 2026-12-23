import LoomSIMD

struct GLTFInstances {
    let count: Int
    private let translation: Int?
    private let rotation: Int?
    private let scale: Int?

    init?(node: JObject, index: Int, store: GLTFStore) throws {
        guard let raw = J.object(node["extensions"])?["EXT_mesh_gpu_instancing"] else { return nil }
        let what = "node \(index) EXT_mesh_gpu_instancing"
        guard node["mesh"] != nil, let ext = J.object(raw), let attributes = J.object(ext["attributes"]), !attributes.isEmpty else {
            throw GLTFError.malformed("\(what) requires a mesh and instance attributes")
        }
        guard node["skin"] == nil else { throw GLTFError.unsupported("\(what) with a skin is not supported") }
        var size: Int?
        for (name, value) in attributes {
            guard let i = J.index(value), i < store.accessors.count else { throw GLTFError.malformed("\(what) accessor is out of range") }
            let a = store.accessors[i]
            if let size, size != a.count { throw GLTFError.malformed("\(what) attribute counts differ") }
            size = a.count
            let float = a.component == .float && !a.normalized
            switch name {
            case "TRANSLATION", "SCALE":
                guard a.element == .vec3, float else { throw GLTFError.malformed("\(what) \(name) must be a float VEC3") }
            case "ROTATION":
                let packed = a.normalized && (a.component == .byte || a.component == .short)
                guard a.element == .vec4, float || packed else { throw GLTFError.malformed("\(what) ROTATION is invalid") }
            default:
                guard name.hasPrefix("_") else { throw GLTFError.malformed("\(what) has an unknown attribute") }
            }
        }
        guard let size else { throw GLTFError.malformed("\(what) has no attributes") }
        count = size
        translation = J.index(attributes["TRANSLATION"])
        rotation = J.index(attributes["ROTATION"])
        scale = J.index(attributes["SCALE"])
    }

    func transforms(store: GLTFStore, world: GLTFBakeTransform) throws -> [GLTFBakeTransform] {
        let translations = try translation.map { try store.floats($0, [.vec3], what: "instance TRANSLATION") }
        let rotations = try rotation.map { try store.floats($0, [.vec4], what: "instance ROTATION") }
        let scales = try scale.map { try store.floats($0, [.vec3], what: "instance SCALE") }
        return try (0 ..< count).map { i in
            let v = i * 3, q = i * 4
            let t = translations.map { GF3($0[v], $0[v + 1], $0[v + 2]) } ?? .zero
            let s = scales.map { GF3($0[v], $0[v + 1], $0[v + 2]) } ?? GF3(repeating: 1)
            var r = GF4(0, 0, 0, 1)
            if let rotations {
                r = GF4(rotations[q], rotations[q + 1], rotations[q + 2], rotations[q + 3])
                let length = simd_length(r)
                guard abs(length - 1) <= 0.01 else { throw GLTFError.malformed("instance \(i) rotation is not a unit quaternion") }
                r /= length
            }
            let transform = world.matrix * GLTFMath.tqs(t, r, s)
            guard GLTFMath.isFinite(transform) else { throw GLTFError.malformed("instance \(i) transform is not finite") }
            return (transform, world.orientation * GLTFMath.orientation(s))
        }
    }
}
