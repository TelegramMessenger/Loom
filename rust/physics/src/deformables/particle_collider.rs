use std::collections::HashMap;

use crate::math::{D3, F4, Quat, V3};

use super::particle_body::ParticleBody;

const REACH_MARGIN_SCALE: f32 = 1.0 / 4096.0;
const REACH_UNIT_TOLERANCE: f32 = 1.0 / 262_144.0;
const REACH_TURNED_SCALE: f32 = 1.0 / 4_194_304.0;

#[inline(always)]
fn is_identity_quat(rotation: Quat) -> bool {
    rotation.x == 0.0
        && rotation.y == 0.0
        && rotation.z == 0.0
        && (rotation.w == 1.0 || rotation.w == -1.0)
}

#[inline(always)]
fn any_gt_v3(a: V3, b: V3) -> bool {
    a.x > b.x || a.y > b.y || a.z > b.z
}

#[inline(always)]
fn any_lt_v3(a: V3, b: V3) -> bool {
    a.x < b.x || a.y < b.y || a.z < b.z
}

#[inline(always)]
fn any_outside_f4(lower: F4, upper: F4, b_lower: F4, b_upper: F4) -> bool {
    lower.0[0] > b_upper.0[0]
        || lower.0[1] > b_upper.0[1]
        || lower.0[2] > b_upper.0[2]
        || lower.0[3] > b_upper.0[3]
        || upper.0[0] < b_lower.0[0]
        || upper.0[1] < b_lower.0[1]
        || upper.0[2] < b_lower.0[2]
        || upper.0[3] < b_lower.0[3]
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ParticleCollider {
    pub center: V3,
    pub half: V3,
    pub rotation: Quat,
    pub rounded: f32,
    pub category: u32,
    pub mask: u32,
    pub one_way: bool,
    pub is_3d: bool,
}

impl ParticleCollider {
    pub const fn new(center: V3, half: V3, rotation: Quat) -> Self {
        Self {
            center,
            half,
            rotation,
            rounded: 0.0,
            category: 1,
            mask: u32::MAX,
            one_way: false,
            is_3d: false,
        }
    }

    pub fn project(&self, point: V3, previous: V3, radius: f32) -> V3 {
        ParticleObstacle::new(*self, radius).project(point, previous)
    }
}

#[derive(Clone, Copy, Debug)]
struct BoxBlock {
    lo_x: F4,
    lo_y: F4,
    lo_z: F4,
    hi_x: F4,
    hi_y: F4,
    hi_z: F4,
}

impl BoxBlock {
    const EMPTY: Self = Self {
        lo_x: F4::splat(f32::INFINITY),
        lo_y: F4::splat(f32::INFINITY),
        lo_z: F4::splat(f32::INFINITY),
        hi_x: F4::splat(f32::NEG_INFINITY),
        hi_y: F4::splat(f32::NEG_INFINITY),
        hi_z: F4::splat(f32::NEG_INFINITY),
    };
}

#[derive(Clone, Debug)]
pub struct ParticleObstacles {
    count: usize,
    min_all_max_move_sq: f32,
    all_box_lower: F4,
    all_box_upper: F4,
    all_sphere_lower: F4,
    all_sphere_upper: F4,
    box_blocks: Vec<BoxBlock>,
    reaches: Vec<ParticleReach>,
    obstacles: Vec<ParticleObstacle>,
}

impl ParticleObstacles {
    pub fn new(colliders: &[ParticleCollider], radius: f32) -> Self {
        let n = colliders.len();
        let mut obstacles = Vec::with_capacity(n);
        let mut reaches = Vec::with_capacity(n);
        let mut box_blocks = vec![BoxBlock::EMPTY; (n + 3) >> 2];
        let mut total_box_lo = F4::new(f32::INFINITY, f32::INFINITY, f32::INFINITY, 0.0);
        let mut total_box_hi = F4::new(
            f32::NEG_INFINITY,
            f32::NEG_INFINITY,
            f32::NEG_INFINITY,
            0.0,
        );
        let mut total_sph_lo = total_box_lo;
        let mut total_sph_hi = total_box_hi;
        let mut min_move = f32::INFINITY;
        for (i, &c) in colliders.iter().enumerate() {
            obstacles.push(ParticleObstacle::new(c, radius));
            let r = ParticleReach::new(c, radius);
            reaches.push(r);
            let b = i >> 2;
            let lane = i & 3;
            box_blocks[b].lo_x.0[lane] = r.box_bounds.lower.0[0];
            box_blocks[b].lo_y.0[lane] = r.box_bounds.lower.0[1];
            box_blocks[b].lo_z.0[lane] = r.box_bounds.lower.0[2];
            box_blocks[b].hi_x.0[lane] = r.box_bounds.upper.0[0];
            box_blocks[b].hi_y.0[lane] = r.box_bounds.upper.0[1];
            box_blocks[b].hi_z.0[lane] = r.box_bounds.upper.0[2];
            total_box_lo = total_box_lo.min(r.box_bounds.lower);
            total_box_hi = total_box_hi.max(r.box_bounds.upper);
            total_sph_lo = total_sph_lo.min(r.sphere.lower);
            total_sph_hi = total_sph_hi.max(r.sphere.upper);
            if r.longest_move_squared < min_move {
                min_move = r.longest_move_squared;
            }
        }
        Self {
            count: n,
            min_all_max_move_sq: if n > 0 { min_move } else { -1.0 },
            all_box_lower: total_box_lo,
            all_box_upper: total_box_hi,
            all_sphere_lower: total_sph_lo,
            all_sphere_upper: total_sph_hi,
            box_blocks,
            reaches,
            obstacles,
        }
    }

    pub fn project(&self, point: V3, previous: V3) -> V3 {
        if self.count == 0 {
            return point;
        }
        let mut result = point;
        let before = F4::from_v3(previous, 0.0);
        let mut now = F4::from_v3(result, 0.0);
        let mut seg_lower = now.min(before);
        let mut seg_upper = now.max(before);
        let mut move_squared = result.dist_sq(previous);
        if move_squared <= self.min_all_max_move_sq {
            if any_outside_f4(seg_lower, seg_upper, self.all_box_lower, self.all_box_upper) {
                return point;
            }
            let mut slx = seg_lower.0[0];
            let mut sly = seg_lower.0[1];
            let mut slz = seg_lower.0[2];
            let mut sux = seg_upper.0[0];
            let mut suy = seg_upper.0[1];
            let mut suz = seg_upper.0[2];
            for (b, blk) in self.box_blocks.iter().enumerate() {
                let miss = [
                    slx > blk.hi_x.0[0]
                        || sly > blk.hi_y.0[0]
                        || slz > blk.hi_z.0[0]
                        || sux < blk.lo_x.0[0]
                        || suy < blk.lo_y.0[0]
                        || suz < blk.lo_z.0[0],
                    slx > blk.hi_x.0[1]
                        || sly > blk.hi_y.0[1]
                        || slz > blk.hi_z.0[1]
                        || sux < blk.lo_x.0[1]
                        || suy < blk.lo_y.0[1]
                        || suz < blk.lo_z.0[1],
                    slx > blk.hi_x.0[2]
                        || sly > blk.hi_y.0[2]
                        || slz > blk.hi_z.0[2]
                        || sux < blk.lo_x.0[2]
                        || suy < blk.lo_y.0[2]
                        || suz < blk.lo_z.0[2],
                    slx > blk.hi_x.0[3]
                        || sly > blk.hi_y.0[3]
                        || slz > blk.hi_z.0[3]
                        || sux < blk.lo_x.0[3]
                        || suy < blk.lo_y.0[3]
                        || suz < blk.lo_z.0[3],
                ];
                if miss[0] && miss[1] && miss[2] && miss[3] {
                    continue;
                }
                let base = b << 2;
                let mut moved_in_block = false;
                for lane in 0..4 {
                    let idx = base + lane;
                    if idx >= self.count {
                        break;
                    }
                    if moved_in_block {
                        if self.reaches[idx].is_passed_bounds(seg_lower, seg_upper, move_squared) {
                            continue;
                        }
                    } else if miss[lane] {
                        continue;
                    }
                    let next = self.obstacles[idx].resolve(result, previous);
                    if next != result {
                        result = next;
                        now = F4::from_v3(result, 0.0);
                        seg_lower = now.min(before);
                        seg_upper = now.max(before);
                        move_squared = result.dist_sq(previous);
                        if move_squared > self.min_all_max_move_sq {
                            return self.project_remainder(
                                result,
                                previous,
                                before,
                                seg_lower,
                                seg_upper,
                                move_squared,
                                idx + 1,
                            );
                        }
                        slx = seg_lower.0[0];
                        sly = seg_lower.0[1];
                        slz = seg_lower.0[2];
                        sux = seg_upper.0[0];
                        suy = seg_upper.0[1];
                        suz = seg_upper.0[2];
                        moved_in_block = true;
                    }
                }
            }
            return result;
        }
        if any_outside_f4(
            seg_lower,
            seg_upper,
            self.all_sphere_lower,
            self.all_sphere_upper,
        ) {
            return point;
        }
        self.project_remainder(result, previous, before, seg_lower, seg_upper, move_squared, 0)
    }

    #[allow(clippy::too_many_arguments)]
    fn project_remainder(
        &self,
        start: V3,
        previous: V3,
        before: F4,
        init_lower: F4,
        init_upper: F4,
        init_move: f32,
        start_index: usize,
    ) -> V3 {
        let mut result = start;
        let mut seg_lower = init_lower;
        let mut seg_upper = init_upper;
        let mut move_squared = init_move;
        for i in start_index..self.count {
            if self.reaches[i].is_passed_bounds(seg_lower, seg_upper, move_squared) {
                continue;
            }
            let next = self.obstacles[i].resolve(result, previous);
            if next != result {
                result = next;
                let now = F4::from_v3(result, 0.0);
                seg_lower = now.min(before);
                seg_upper = now.max(before);
                move_squared = result.dist_sq(previous);
            }
        }
        result
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ParticleReachBounds {
    pub lower: F4,
    pub upper: F4,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ParticleReach {
    pub sphere: ParticleReachBounds,
    pub box_bounds: ParticleReachBounds,
    pub longest_move_squared: f32,
}

impl ParticleReach {
    pub fn new(collider: ParticleCollider, radius: f32) -> Self {
        let shell = radius + collider.rounded;
        let center = collider.center;
        let half = collider.half;
        let rotation = collider.rotation;
        let shell_vec = V3::splat(shell);
        let bound = (half + shell_vec).len();
        let bound_vec = V3::splat(bound);
        let sphere = ParticleReachBounds {
            lower: F4::from_v3(center - bound_vec, 0.0),
            upper: F4::from_v3(center + bound_vec, 0.0),
        };
        let is_identity = is_identity_quat(rotation);
        let margin = shell + (half + shell_vec).max_component() * REACH_MARGIN_SCALE;
        let reach: V3;
        let is_unit: bool;
        if is_identity {
            reach = half.abs() + V3::splat(margin);
            is_unit = true;
        } else {
            let x = rotation.act(V3::new(half.x, 0.0, 0.0));
            let y = rotation.act(V3::new(0.0, half.y, 0.0));
            let z = rotation.act(V3::new(0.0, 0.0, half.z));
            reach = x.abs() + y.abs() + z.abs() + V3::splat(margin);
            is_unit = (rotation.len_sq() - 1.0).abs() < REACH_UNIT_TOLERANCE;
        }
        let turned = reach + (center.abs() + reach) * REACH_TURNED_SCALE;
        let box_bounds = ParticleReachBounds {
            lower: F4::from_v3(center - turned, 0.0).max(sphere.lower),
            upper: F4::from_v3(center + turned, 0.0).min(sphere.upper),
        };
        let size = reach.max_component();
        let longest_move_squared = if is_unit && !collider.one_way {
            size * size
        } else {
            -1.0
        };
        Self {
            sphere,
            box_bounds,
            longest_move_squared,
        }
    }

    #[inline(always)]
    pub fn is_passed(&self, now: F4, before: F4, move_squared: f32) -> bool {
        self.is_passed_bounds(now.min(before), now.max(before), move_squared)
    }

    #[inline(always)]
    pub fn is_passed_bounds(&self, lower: F4, upper: F4, move_squared: f32) -> bool {
        if any_outside_f4(lower, upper, self.sphere.lower, self.sphere.upper) {
            return true;
        }
        move_squared <= self.longest_move_squared
            && any_outside_f4(lower, upper, self.box_bounds.lower, self.box_bounds.upper)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ParticleObstacle {
    lower: V3,
    upper: V3,
    extent: V3,
    center: V3,
    half: V3,
    rotation: Quat,
    inverse: Quat,
    shell: f32,
    one_way: bool,
    is_3d: bool,
    is_identity: bool,
}

impl ParticleObstacle {
    pub fn new(collider: ParticleCollider, radius: f32) -> Self {
        let shell = radius + collider.rounded;
        let extent = collider.half + V3::splat(shell);
        let bound = extent.len();
        let bound_vec = V3::splat(bound);
        Self {
            lower: collider.center - bound_vec,
            upper: collider.center + bound_vec,
            extent,
            center: collider.center,
            half: collider.half,
            rotation: collider.rotation,
            inverse: collider.rotation.conjugate(),
            shell,
            one_way: collider.one_way,
            is_3d: collider.is_3d,
            is_identity: is_identity_quat(collider.rotation),
        }
    }

    #[inline(always)]
    pub fn project(&self, point: V3, previous: V3) -> V3 {
        if any_gt_v3(point.min(previous), self.upper)
            || any_lt_v3(point.max(previous), self.lower)
        {
            return point;
        }
        self.resolve(point, previous)
    }

    #[inline(always)]
    pub fn contains(&self, point: V3) -> bool {
        if any_gt_v3(point, self.upper) || any_lt_v3(point, self.lower) {
            return false;
        }
        let local = if self.is_identity {
            point - self.center
        } else {
            self.inverse.act(point - self.center)
        };
        if self.one_way {
            let surface = -self.half.y - self.shell;
            if local.y > surface + 0.015 || local.y <= surface {
                return false;
            }
            return local.x.abs() < self.half.x + self.shell;
        }
        if any_gt_v3(local, self.extent) || any_lt_v3(local, -self.extent) {
            return false;
        }
        let closest = local.clamp(-self.half, self.half);
        (local - closest).len_sq() < self.shell * self.shell
    }

    pub fn resolve(&self, point: V3, previous: V3) -> V3 {
        let local = if self.is_identity {
            point - self.center
        } else {
            self.inverse.act(point - self.center)
        };
        let old = if self.is_identity {
            previous - self.center
        } else {
            self.inverse.act(previous - self.center)
        };
        if self.one_way {
            let surface = -self.half.y - self.shell;
            if old.y > surface + 0.015 || local.y <= surface {
                return point;
            }
            let fraction = if old.y < surface {
                (surface - old.y) / (local.y - old.y)
            } else {
                0.0
            };
            let crossing = old.x + fraction * (local.x - old.x);
            if crossing.abs() >= self.half.x + self.shell {
                return point;
            }
            let out = V3::new(local.x, surface, local.z);
            return self.center
                + if self.is_identity {
                    out
                } else {
                    self.rotation.act(out)
                };
        }
        if any_gt_v3(old.min(local), self.extent) || any_lt_v3(old.max(local), -self.extent) {
            return point;
        }
        if old != local && self.shell > 0.0 {
            if let Some(slide) = self.sweep(old, local, self.shell) {
                return self.center
                    + if self.is_identity {
                        slide
                    } else {
                        self.rotation.act(slide)
                    };
            }
        }
        let closest = local.clamp(-self.half, self.half);
        let delta = local - closest;
        let squared = delta.len_sq();
        if squared >= self.shell * self.shell {
            return point;
        }
        if squared > 0.00000001 {
            let out = closest + delta * (self.shell / squared.sqrt());
            return self.center
                + if self.is_identity {
                    out
                } else {
                    self.rotation.act(out)
                };
        }
        let room = self.half - local.abs();
        let axis = if room.x < room.y {
            if self.is_3d && room.z < room.x { 2 } else { 0 }
        } else if self.is_3d && room.z < room.y {
            2
        } else {
            1
        };
        let mut result = local;
        result.set_axis(
            axis,
            (self.half.axis(axis) + self.shell) * if local.axis(axis) < 0.0 { -1.0 } else { 1.0 },
        );
        self.center
            + if self.is_identity {
                result
            } else {
                self.rotation.act(result)
            }
    }

    fn sweep(&self, old: V3, local: V3, shell: f32) -> Option<V3> {
        let start = old.to_d3();
        let end = local.to_d3();
        let motion = end - start;
        let box_half = self.half.to_d3();
        let radius = shell as f64;
        let initial = start - start.clamp(-box_half, box_half);
        let distance = initial.len();
        if distance <= 0.0 || initial.dot(motion) >= 0.0 {
            return None;
        }
        if distance <= radius {
            let normal = initial / distance;
            let world_normal = if self.is_identity {
                normal.to_v3()
            } else {
                self.rotation.act(normal.to_v3())
            };
            let scale = normal.abs().dot(start.abs())
                + (world_normal.abs().dot(self.center.abs()) as f64);
            let tolerance = 2.0 * (f32::EPSILON as f64) * scale;
            if radius - distance > tolerance {
                return None;
            }
            return Some((end + normal * (radius - distance - normal.dot(motion))).to_v3());
        }
        let mut lower = 0.0_f64;
        while lower < 1.0 {
            let mut upper = 1.0_f64;
            for axis in 0..3 {
                let m = motion.axis(axis);
                if m != 0.0 {
                    let a = (-box_half.axis(axis) - start.axis(axis)) / m;
                    let b = (box_half.axis(axis) - start.axis(axis)) / m;
                    if a > lower {
                        upper = upper.min(a);
                    }
                    if b > lower {
                        upper = upper.min(b);
                    }
                }
            }
            let midpoint = start + motion * ((lower + upper) * 0.5);
            let offset = midpoint - midpoint.clamp(-box_half, box_half);
            let slope = D3::new(
                if offset.x == 0.0 { 0.0 } else { motion.x },
                if offset.y == 0.0 { 0.0 } else { motion.y },
                if offset.z == 0.0 { 0.0 } else { motion.z },
            );
            let speed_squared = slope.len_sq();
            if speed_squared <= 0.0 {
                return None;
            }
            let nearest_time = -offset.dot(slope) / speed_squared;
            let half_span = (upper - lower) * 0.5;
            if nearest_time <= -half_span {
                return None;
            }
            let minimum = offset + slope * nearest_time.min(half_span);
            if minimum.len_sq() < radius * radius {
                let perpendicular = offset + slope * nearest_time;
                let depth = (radius * radius - perpendicular.len_sq()).max(0.0);
                let normal = (perpendicular - slope * (depth / speed_squared).sqrt()) / radius;
                let support = normal.abs().dot(box_half) + radius;
                return Some((end + normal * (support - normal.dot(end))).to_v3());
            }
            lower = upper;
        }
        None
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ParticleSensor {
    pub key: i32,
    pub name: String,
    pub shape: ParticleCollider,
}

impl ParticleSensor {
    pub fn new(key: i32, name: impl Into<String>, shape: ParticleCollider) -> Self {
        Self {
            key,
            name: name.into(),
            shape,
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct ParticleSensorTracker {
    touched: HashMap<i32, String>,
}

impl ParticleSensorTracker {
    pub fn new() -> Self {
        Self {
            touched: HashMap::new(),
        }
    }

    pub fn track<F>(&mut self, body: &ParticleBody, sensors: &[ParticleSensor], mut report: F)
    where
        F: FnMut(&str, bool),
    {
        if sensors.is_empty() && self.touched.is_empty() {
            return;
        }
        let mut next: HashMap<i32, String> = HashMap::with_capacity(self.touched.len());
        let (bounds_lower, bounds_upper) = body.bounds();
        let lower = F4::from_v3(bounds_lower, 0.0);
        let upper = F4::from_v3(bounds_upper, 0.0);
        let radius = body.radius;
        let positions = &body.positions;
        for sensor in sensors {
            if body.category & sensor.shape.mask == 0 || body.mask & sensor.shape.category == 0 {
                continue;
            }
            let c = sensor.shape;
            let shell = radius + c.rounded;
            let extent = c.half + V3::splat(shell);
            if is_identity_quat(c.rotation) && !c.one_way {
                if any_gt_v3(bounds_lower, c.center + extent)
                    || any_lt_v3(bounds_upper, c.center - extent)
                {
                    continue;
                }
            } else {
                let bound = V3::splat(extent.len());
                if any_gt_v3(bounds_lower, c.center + bound)
                    || any_lt_v3(bounds_upper, c.center - bound)
                {
                    continue;
                }
                if ParticleReach::new(c, radius).is_passed_bounds(lower, upper, 0.0) {
                    continue;
                }
            }
            if next.contains_key(&sensor.key) {
                continue;
            }
            let obstacle = ParticleObstacle::new(c, radius);
            let mut overlap = false;
            for &p in positions {
                if obstacle.contains(p) {
                    overlap = true;
                    break;
                }
            }
            if overlap {
                next.insert(sensor.key, sensor.name.clone());
                if self.touched.get(&sensor.key).map(String::as_str) != Some(sensor.name.as_str())
                {
                    report(&sensor.name, true);
                }
            }
        }
        if !self.touched.is_empty() {
            let mut exited: Vec<(i32, String)> = Vec::new();
            for (&key, name) in &self.touched {
                if next.get(&key).map(String::as_str) != Some(name.as_str()) {
                    exited.push((key, name.clone()));
                }
            }
            if exited.len() > 1 {
                exited.sort_by_key(|(key, _)| *key);
            }
            for (_, name) in exited {
                report(&name, false);
            }
        }
        self.touched = next;
    }
}
