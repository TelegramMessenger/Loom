import LoomSIMD

extension P3World {
    package func addHeightfield(_ body: Int32, samples: P3HeightSamples, cell: V3, definition: P3ShapeDef, initialRanges: [SIMD2<Float>]? = nil) -> [Int32] {
        guard isValid(body), sims[body].type == .static, samples.columns >= 2, samples.rows >= 2,
              p3Valid(cell), abs(cell.x) >= 1e-6, abs(cell.y) >= 1e-6, abs(cell.z) >= 1e-6,
              validShapeDefinition(definition) else { return [] }
        let rotation = definition.rotation
        let local = P3Transform(p: definition.position, q: simd_length(rotation.vector) > 1e-6 ? simd_normalize(rotation) : p3Identity)
        var ids: [Int32] = []
        let side = P3HeightSamples.patchSide
        let count = ((samples.columns - 2) / side + 1) * ((samples.rows - 2) / side + 1)
        guard canInsertShapes(count) else { return [] }
        ids.reserveCapacity(count)
        let ranges = initialRanges.flatMap { values in
            values.count == count && values.allSatisfy { p3Valid($0.x) && p3Valid($0.y) && $0.x <= $0.y } ? values : nil
        }
        for j in stride(from: 0, to: samples.rows - 1, by: side) {
            for i in stride(from: 0, to: samples.columns - 1, by: side) {
                var patch = P3HeightfieldPatch(samples: samples, x: i..<min(i + side, samples.columns - 1),
                                               z: j..<min(j + side, samples.rows - 1), cell: cell)
                patch.refit(ranges?[ids.count])
                let index: Int32
                if let slot = freeHeightfields.popLast() {
                    index = slot
                    heightfields[Int(index)] = patch
                } else {
                    index = Int32(heightfields.count)
                    heightfields.append(patch)
                }
                ids.append(insertShape(body, kind: .heightfield, poly: index, radius: 0, halfHeight: 0, local: local, definition))
            }
        }
        return ids
    }

    package func refitHeightfield(_ id: Int32) {
        guard isLiveShape(id), shapes[id].kind == .heightfield else { return }
        let shape = shapes[id]
        let index = Int(shape.poly)
        guard index >= 0, index < heightfields.count, heightfields[index] != nil else { return }
        heightfields[index]?.refit()
        let box = refreshBounds(id, sims[shape.body].transform, shapes)
        if box != shape.fat {
            staticTree.move(shape.proxy, box)
            shapes[id].fat = box
        }
        wakeHeightfieldOverlaps(in: box.union(shape.fat))
    }

    func wakeHeightfieldOverlaps(in box: P3AABB) {
        dynamicTree.visit(box.inflated(p3SpeculativeDistance), stack: searchStack) { id in
            wake(shapes[id].body)
            markMoved(id)
        }
    }

    func visitProxies(_ id: Int32, bounds: @autoclosure () -> P3AABB, translation: V3 = .zero, _ visit: (P3Proxy) -> Void) {
        guard shapes[id].kind == .heightfield else { visit(shapeProxy(id)); return }
        guard let patch = heightfieldPatch(shapes[id].poly) else { return }
        patch.visit(bounds(), translation: translation) { a, b, c, _ in
            visit(P3Proxy(triangle: a, b, c))
        }
    }

    func heightfieldManifold(_ s: Int32, _ patch: P3HeightfieldPatch, _ xf: P3Transform, _ inverse: P3Transform, _ rows: P3GeometryRows, _ scratch: inout P3Scratch) -> P3LocalManifold {
        let shape = shapes[s]
        let hull = shape.kind == .poly ? polys[shape.poly] : nil
        let countVertices = hull.map { Int($0.vCount) } ?? (shape.kind == .capsule ? 2 : 1)
        @inline(__always) func vertex(_ i: Int) -> V3 {
            if let hull { return rows.verts[Int(hull.vStart) + i] }
            return V3(0, i == 0 ? shape.halfHeight : -shape.halfHeight, 0)
        }
        let diagonal = V3(1 / patch.cell.x, 0, 1 / patch.cell.z)
        var lo = inverse.apply(vertex(0)), hi = lo
        var near = dot3(lo, diagonal), far = near
        for i in 1..<countVertices {
            let vertex = inverse.apply(vertex(i))
            lo = vmin3(lo, vertex)
            hi = vmax3(hi, vertex)
            let projection = dot3(vertex, diagonal)
            near = min(near, projection)
            far = max(far, projection)
        }
        let margin = (shape.radius + p3SpeculativeDistance) * len3(diagonal) + 1e-4 * (1 + max(abs(near), abs(far)))
        near -= margin
        far += margin
        let box = P3AABB(lower: lo, upper: hi).inflated(shape.radius).inflated(p3SpeculativeDistance)
        var best = P3LocalManifold()
        var deepest = Float.infinity
        var points: ContiguousArray<P3ClipVertex> = []
        swap(&points, &scratch.terrainPoints)
        defer { swap(&points, &scratch.terrainPoints) }
        var count = 0
        func reduce() {
            var m = P3LocalManifold()
            P3Collide.reduce(points, count, best.normal, &m)
            count = m.count
            for i in 0..<count {
                let p = m.point(i)
                points[i] = P3ClipVertex(p: p.p, key: p.id, sep: p.separation)
            }
        }
        patch.visit(box) { a, b, c, key in
            let boundary = dot3(b, diagonal)
            if key & 1 == 0 ? near > boundary : far < boundary { return }
            if shape.kind == .sphere {
                let center = inverse.p
                let nearest = simd_clamp(center, vmin3(a, vmin3(b, c)), vmax3(a, vmax3(b, c)))
                let reach = shape.radius + min(deepest, p3SpeculativeDistance)
                if lenSq3(nearest - center) > reach * reach { return }
            }
            let n = norm3(cross3(b - a, c - a))
            let front = SIMD4(n, dot3(n, a))
            let m: P3LocalManifold
            if shape.kind == .sphere {
                m = P3Collide.spherePoly(shape.radius, P3Proxy(triangle: a, b, c), xf, 2) { $0 == 0 ? front : -front }
            } else {
                scratch.transformTriangle(a, b, c, front, xf)
                let tri = P3PolyData(vStart: 0, vCount: 3, planeStart: 0, fCount: 2, faceStart: triangleFaceStart, eStart: triangleEdgeStart,
                                     eCount: 3, flat: true, centerAndRadius: SIMD4((a + b + c) / 3, 0))
                switch shape.kind {
                case .capsule:
                    let h = V3(0, shape.halfHeight, 0)
                    m = P3Collide.segmentPoly(h, -h, shape.radius, rows.view(tri), xf, &scratch, terrain: true)
                case .poly:
                    var cache = P3SatCache()
                    guard let hull else { return }
                    m = P3Collide.polys(hull, tri, rows, xf, &scratch, &cache, terrain: true)
                default: return
                }
            }
            for i in 0..<m.count {
                let p = m.point(i)
                let id = (key << 21) | ((p.id ^ (p.id >> 11)) & 0x1F_FFFF)
                let aligned = dot3(best.normal, m.normal) > 0.95
                if p.separation < deepest {
                    deepest = p.separation
                    best.normal = m.normal
                    if !aligned { count = 0 }
                    if shape.kind == .sphere {
                        best.count = 0
                        best.add(p.p, p.separation, id)
                    }
                } else if !aligned { continue }
                if shape.kind != .sphere {
                    if count >= 32 { reduce() }
                    guard count < 32 else { continue }
                    points[count] = P3ClipVertex(p: p.p, key: id, sep: p.separation)
                    count += 1
                }
            }
        }
        if count > 0 { P3Collide.reduce(points, count, best.normal, &best) }
        return best
    }
}

extension P3Scratch {
    @inline(__always) mutating func transformTriangle(_ a: V3, _ b: V3, _ c: V3, _ front: SIMD4<Float>, _ xf: P3Transform) {
        verts[0] = xf.apply(a)
        verts[1] = xf.apply(b)
        verts[2] = xf.apply(c)
        planes[0] = P3Collide.transformPlane(front, xf)
        planes[1] = P3Collide.transformPlane(-front, xf)
    }
}

extension P3Collide {
    static func triangleContainsContact(_ near: V3, _ opposite: V3, _ a: V3, _ b: V3, _ c: V3, _ plane: SIMD4<Float>, _ separation: Float) -> Bool {
        let n = V3(plane.x, plane.y, plane.z)
        var far = opposite
        let low = dot3(n, near), high = dot3(n, far)
        let depth = max(0, -separation)
        let clearance = depth + 0.0001 + max(abs(dot3(n, a) - plane.w), max(abs(dot3(n, b) - plane.w), abs(dot3(n, c) - plane.w)))
        if low < plane.w, high > low {
            far = near + (far - near) * min(1, max(0, (plane.w + clearance - low) / (high - low)))
        } else {
            far = near
        }
        let face = cross3(b - a, c - a)
        func inside(_ p: V3, _ q: V3) -> Bool {
            let inward = cross3(face, q - p)
            return min(dot3(inward, near - p), dot3(inward, far - p)) > clearance * len3(inward)
        }
        return inside(a, b) && inside(b, c) && inside(c, a)
    }

    static func triangleEdges(_ rows: P3GeometryRows, _ p: V3, _ q: V3, _ r: V3, _ center: V3, _ geometry: P3PolyData, _ faceSep: Float) -> (sep: Float, axis: V3, i: Int, j: Int) {
        let d0 = q - p, d1 = r - q, d2 = p - r
        let lengths = V3(len3(d0), len3(d1), len3(d2))
        let verts = P3Rows(rows.verts, from: geometry.vStart)
        let edges = P3Rows(rows.edges, from: geometry.eStart)
        let delta = center - geometry.centroid
        var best = -Float.infinity, normal = V3.zero, edge = -1, side = -1
        let threshold = min(p3SpeculativeDistance, max(faceSep, 1.05 * faceSep) + 0.1 * p3LinearSlop)
        let radius = geometry.interiorRadius - 1e-4 * (1 + len3(center) + len3(p) + len3(q) + len3(r) + geometry.interiorRadius)
        for step in 0..<(geometry.isBox ? 3 : Int(geometry.eCount)) {
            let i = geometry.isBox ? P3HullBuilder.boxEdgeDirections[step] : step
            let e = edges[i]
            let d = verts[Int(e.v2)] - verts[Int(e.v1)]
            let a = cross3(d, d0), b = cross3(d, d1), c = cross3(d, d2)
            let l = V3(len3(a), len3(b), len3(c))
            let valid = l .>= lengths * (1e-5 * len3(d)) + 1e-9
            let divisor = l.replacing(with: V3(repeating: 1), where: .!valid)
            let x = V3(a.x, b.x, c.x) / divisor
            let y = V3(a.y, b.y, c.y) / divisor
            let z = V3(a.z, b.z, c.z) / divisor
            func project(_ v: V3) -> V3 { x * v.x + y * v.y + z * v.z }
            let p0 = project(p), p1 = project(q), p2 = project(r)
            let loB = vmin3(p0, vmin3(p1, p2)), hiB = vmax3(p0, vmax3(p1, p2))
            let origin = project(geometry.centroid)
            let bound = vmax3(loB - origin, origin - hiB) - radius
            if !any(bound .> V3(repeating: max(best, threshold))) { continue }
            var lo = project(verts[0]), hi = lo
            for k in 1..<Int(geometry.vCount) {
                let v = project(verts[k])
                lo = vmin3(lo, v)
                hi = vmax3(hi, v)
            }
            let positive = loB - hi, negative = lo - hiB
            let separation = vmax3(positive, negative).replacing(with: V3(repeating: -.infinity), where: .!valid)
            if any(separation .> V3(repeating: best)) {
                for j in 0..<3 where separation[j] > best {
                    best = separation[j]
                    edge = i
                    side = j
                    normal = V3(x[j], y[j], z[j])
                    if negative[j] > positive[j] || (negative[j] == positive[j] && dot3(normal, delta) < 0) { normal = -normal }
                    if best > p3SpeculativeDistance { return (best, normal, edge, side) }
                }
            }
        }
        return (best, normal, edge, side)
    }
}
