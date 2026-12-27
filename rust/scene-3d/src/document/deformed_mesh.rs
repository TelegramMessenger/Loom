use super::*;
use loom_physics::deformables::{ParticleBody, ParticleKind};
use loom_raster_3d::{Mesh, Vertex};

fn vertex(position: V, normal: V) -> Vertex {
    Vertex {
        position,
        normal: crate::raster::unpack_normal(loom_terrain_particles::Vertex::pack_normal(normal)),
        color: u32::MAX,
        uv: [0.; 2],
    }
}

pub(super) fn draw(body: &ParticleBody, alpha: f32) -> Option<Mesh> {
    let points: Vec<_> = (0..body.positions.len())
        .map(|i| body.sample(i, alpha).to_array())
        .collect();
    let mut vertices = Vec::new();
    let mut indices = Vec::new();
    if matches!(body.kind, ParticleKind::Rope | ParticleKind::Chain) {
        for edge in body.edges.iter().filter(|e| e.intact && e.b == e.a + 1) {
            let a = points[edge.a];
            let b = points[edge.b];
            let delta = sub(b, a);
            if dot(delta, delta) <= 1e-8 {
                continue;
            }
            let axis = normalized(delta);
            let base = if axis[1].abs() < 0.9 {
                [0., 1., 0.]
            } else {
                [1., 0., 0.]
            };
            let x = normalized(cross(axis, base));
            let y = cross(axis, x);
            let ring = [x, y, scale(x, -1.), scale(y, -1.)].map(|v| scale(v, body.radius));
            for i in 0..4 {
                let u = ring[i];
                let v = ring[(i + 1) % 4];
                let normal = normalized(add(u, v));
                let start = vertices.len() as u32;
                vertices.extend(
                    [add(a, u), add(a, v), add(b, v), add(b, u)].map(|p| vertex(p, normal)),
                );
                indices.extend([0, 1, 2, 0, 2, 3].map(|offset| start + offset));
            }
        }
    } else {
        let faces = body.active_triangles();
        let mut normals = vec![[0.; 3]; points.len()];
        for &[a, b, c] in &faces {
            let normal = cross(sub(points[b], points[a]), sub(points[c], points[a]));
            for i in [a, b, c] {
                normals[i] = add(normals[i], normal);
                indices.push(i as u32);
            }
        }
        vertices.extend(points.iter().zip(normals).map(|(&position, n)| {
            vertex(
                position,
                if dot(n, n) > 1e-12 {
                    normalized(n)
                } else {
                    [0., 0., 1.]
                },
            )
        }));
        if body.kind == ParticleKind::Cloth {
            let count = vertices.len();
            for i in 0..count {
                let front = vertices[i];
                vertices.push(vertex(front.position, scale(front.normal, -1.)));
            }
            for [a, b, c] in faces {
                indices.extend([c, b, a].map(|i| (i + count) as u32));
            }
        }
    }
    Mesh::new(vertices, indices).ok()
}
