use crate::math::{F4, V3};

use super::particle_body::{ParticleBody, ParticleKind};

#[derive(Clone, Copy, Debug)]
struct EdgeBlock {
    ax: F4,
    ay: F4,
    ox: F4,
    oy: F4,
    ey: F4,
    inv_sq: F4,
    slope: F4,
}

impl EdgeBlock {
    const EMPTY: Self = Self {
        ax: F4::splat(f32::NAN),
        ay: F4::splat(f32::NAN),
        ox: F4::splat(f32::NAN),
        oy: F4::splat(f32::NAN),
        ey: F4::splat(f32::NAN),
        inv_sq: F4::ZERO,
        slope: F4::ZERO,
    };
}

#[derive(Clone, Copy, Debug)]
struct FaceBlock {
    nx: F4,
    ny: F4,
    nz: F4,
    d: F4,
}

impl FaceBlock {
    const EMPTY: Self = Self {
        nx: F4::ZERO,
        ny: F4::ZERO,
        nz: F4::ZERO,
        d: F4::splat(f32::INFINITY),
    };
}

#[derive(Clone, Debug)]
pub struct ParticleSurface {
    pub lower: V3,
    pub upper: V3,
    pub category: u32,
    pub mask: u32,
    edge_blocks: Vec<EdgeBlock>,
    edge_normals: Vec<[f32; 2]>,
    depth: f32,
    face_blocks: Vec<FaceBlock>,
}

impl ParticleSurface {
    pub fn new(body: &ParticleBody) -> Option<Self> {
        if body.kind != ParticleKind::Soft {
            return None;
        }
        let points = &body.positions;
        let (lower, upper) = body.bounds();
        let category = body.category;
        let mask = body.mask;
        let depth = points[0].z;

        if body.triangles.is_empty() {
            let n = points.len();
            let mut blocks = vec![EdgeBlock::EMPTY; (n + 3) >> 2];
            let mut normals = vec![[0.0_f32; 2]; n];
            for i in 0..n {
                let a = points[i];
                let b = points[if i + 1 == n { 0 } else { i + 1 }];
                let off = b - a;
                let sq = off.len_sq();
                let blk = i >> 2;
                let lane = i & 3;
                blocks[blk].ax.0[lane] = a.x;
                blocks[blk].ay.0[lane] = a.y;
                blocks[blk].ey.0[lane] = b.y;
                blocks[blk].slope.0[lane] = if off.y != 0.0 { off.x / off.y } else { 0.0 };
                if sq > 1e-12 {
                    let inv_len = 1.0 / sq.sqrt();
                    blocks[blk].ox.0[lane] = off.x;
                    blocks[blk].oy.0[lane] = off.y;
                    blocks[blk].inv_sq.0[lane] = 1.0 / sq;
                    normals[i] = [off.y * inv_len, -off.x * inv_len];
                }
            }
            Some(Self {
                lower,
                upper,
                category,
                mask,
                edge_blocks: blocks,
                edge_normals: normals,
                depth,
                face_blocks: Vec::new(),
            })
        } else {
            let tri_count = body.triangles.len();
            let mut blocks = vec![FaceBlock::EMPTY; (tri_count + 3) >> 2];
            let mut valid_count = 0usize;
            for face in &body.triangles {
                let a = points[face[0]];
                let b = points[face[1]];
                let c = points[face[2]];
                let cross = (b - a).cross(c - a);
                if cross.len_sq() > 1e-12 {
                    let normal = cross.normalize();
                    let blk = valid_count >> 2;
                    let lane = valid_count & 3;
                    blocks[blk].nx.0[lane] = normal.x;
                    blocks[blk].ny.0[lane] = normal.y;
                    blocks[blk].nz.0[lane] = normal.z;
                    blocks[blk].d.0[lane] = a.dot(normal);
                    valid_count += 1;
                }
            }
            let used_blocks = (valid_count + 3) >> 2;
            blocks.truncate(used_blocks);
            Some(Self {
                lower,
                upper,
                category,
                mask,
                edge_blocks: Vec::new(),
                edge_normals: Vec::new(),
                depth,
                face_blocks: blocks,
            })
        }
    }

    #[inline(always)]
    pub fn overlaps(&self, lower: V3, upper: V3, radius: f32) -> bool {
        let r = V3::splat(radius);
        let lo = self.lower - r;
        let hi = self.upper + r;
        !(lo.x > upper.x || lo.y > upper.y || lo.z > upper.z)
            && !(hi.x < lower.x || hi.y < lower.y || hi.z < lower.z)
    }

    pub fn project(&self, point: V3, radius: f32) -> V3 {
        if !self.overlaps(point, point, radius) {
            return point;
        }
        if !self.face_blocks.is_empty() {
            let px = F4::splat(point.x);
            let py = F4::splat(point.y);
            let pz = F4::splat(point.z);
            let mut separation = f32::NEG_INFINITY;
            let mut best_nx: f32 = 0.0;
            let mut best_ny: f32 = 0.0;
            let mut best_nz: f32 = 0.0;
            let mut found = false;
            for blk in &self.face_blocks {
                let dist = px * blk.nx + py * blk.ny + pz * blk.nz - blk.d;
                if dist.0[0] > radius
                    || dist.0[1] > radius
                    || dist.0[2] > radius
                    || dist.0[3] > radius
                {
                    return point;
                }
                let max_d = dist.0[0].max(dist.0[1]).max(dist.0[2]).max(dist.0[3]);
                if max_d > separation {
                    for lane in 0..4 {
                        if dist.0[lane] > separation {
                            separation = dist.0[lane];
                            best_nx = blk.nx.0[lane];
                            best_ny = blk.ny.0[lane];
                            best_nz = blk.nz.0[lane];
                            found = true;
                        }
                    }
                }
            }
            if !found {
                return point;
            }
            return point + V3::new(best_nx, best_ny, best_nz) * (radius - separation).min(radius * 3.0);
        }
        if self.edge_blocks.is_empty() {
            return point;
        }
        let px = F4::splat(point.x);
        let py = F4::splat(point.y);
        let zero = F4::ZERO;
        let one = F4::ONE;
        let mut inside = false;
        let mut distance_squared = f32::INFINITY;
        let mut closest = V3::new(0.0, 0.0, self.depth);
        let mut best_index: Option<usize> = None;
        for (b, blk) in self.edge_blocks.iter().enumerate() {
            let cross_y = [
                (blk.ay.0[0] > point.y) != (blk.ey.0[0] > point.y),
                (blk.ay.0[1] > point.y) != (blk.ey.0[1] > point.y),
                (blk.ay.0[2] > point.y) != (blk.ey.0[2] > point.y),
                (blk.ay.0[3] > point.y) != (blk.ey.0[3] > point.y),
            ];
            if cross_y[0] || cross_y[1] || cross_y[2] || cross_y[3] {
                let hit_x = blk.ax + blk.slope * (py - blk.ay);
                if cross_y[0] && point.x < hit_x.0[0] {
                    inside = !inside;
                }
                if cross_y[1] && point.x < hit_x.0[1] {
                    inside = !inside;
                }
                if cross_y[2] && point.x < hit_x.0[2] {
                    inside = !inside;
                }
                if cross_y[3] && point.x < hit_x.0[3] {
                    inside = !inside;
                }
            }
            let dx = px - blk.ax;
            let dy = py - blk.ay;
            let t = ((dx * blk.ox + dy * blk.oy) * blk.inv_sq).clamp(zero, one);
            let cx = blk.ax + t * blk.ox;
            let cy = blk.ay + t * blk.oy;
            let rx = px - cx;
            let ry = py - cy;
            let sq = rx * rx + ry * ry;
            if sq.0[0] < distance_squared
                || sq.0[1] < distance_squared
                || sq.0[2] < distance_squared
                || sq.0[3] < distance_squared
            {
                let base = b << 2;
                for lane in 0..4 {
                    if sq.0[lane] < distance_squared {
                        distance_squared = sq.0[lane];
                        closest.x = cx.0[lane];
                        closest.y = cy.0[lane];
                        best_index = Some(base + lane);
                    }
                }
            }
        }
        let aside = point.z - self.depth;
        let Some(best_index) = best_index else {
            return point;
        };
        if !inside && distance_squared + aside * aside >= radius * radius {
            return point;
        }
        let normal = self.edge_normals[best_index];
        let mut delta = closest + V3::new(normal[0], normal[1], 0.0) * radius - point;
        let length = delta.len();
        if length > radius * 3.0 {
            delta *= radius * 3.0 / length;
        }
        point + delta
    }
}

#[derive(Clone, Debug)]
pub struct ParticleSurfaces {
    bounds: Vec<(F4, F4)>,
    surfaces: Vec<ParticleSurface>,
    radius: f32,
}

impl ParticleSurfaces {
    pub fn new(surfaces: Vec<ParticleSurface>, radius: f32) -> Self {
        let r = V3::splat(radius);
        let bounds = surfaces
            .iter()
            .map(|s| (F4::from_v3(s.lower - r, 0.0), F4::from_v3(s.upper + r, 0.0)))
            .collect();
        Self {
            bounds,
            surfaces,
            radius,
        }
    }

    pub fn project(&self, point: V3) -> V3 {
        let mut result = point;
        let mut now = F4::from_v3(point, 0.0);
        for (i, &(lo, hi)) in self.bounds.iter().enumerate() {
            let outside = lo.0[0] > now.0[0]
                || lo.0[1] > now.0[1]
                || lo.0[2] > now.0[2]
                || lo.0[3] > now.0[3]
                || hi.0[0] < now.0[0]
                || hi.0[1] < now.0[1]
                || hi.0[2] < now.0[2]
                || hi.0[3] < now.0[3];
            if !outside {
                result = self.surfaces[i].project(result, self.radius);
                now = F4::from_v3(result, 0.0);
            }
        }
        result
    }
}
