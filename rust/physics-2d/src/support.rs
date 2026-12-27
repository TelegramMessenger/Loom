use crate::box_tree::BoxTree;
use crate::collision::{FLUSH_TOLERANCE, SINKING_IN_ONE_STEP};
use crate::lanes::LANES;
use crate::math::{Transform, V2, dot, inv_rotate, max, min, rotate};
use crate::pair_map::{PairMap, pair_key};
use crate::physics_world::contact_flags::{LEFT_OUT, SENSOR, TOUCHING};
use crate::touches::Contacts;
use crate::world::{Bodies, StaticContact};

pub(crate) mod collide_result {
    pub const PROCESSED: u8 = 1;
    pub const DISJOINT: u8 = 2;
    pub const TOUCHING: u8 = 4;
    pub const APPROACHING: u8 = 8;
    pub const COVERED: u8 = 16;
    pub const ON_STATIC: u8 = 32;
    pub const CHANGED: u8 = 64;
}

#[derive(Clone, Copy)]
pub(crate) struct ContactView<'a> {
    pub bodies: Bodies<'a>,
    pub contacts: &'a Contacts,
}

impl Bodies<'_> {
    fn reach(&self, shape: i32, along: V2, from: V2, pose: Option<Transform>, dt: f32) -> f32 {
        let s = &self.shapes[shape as usize];
        let (state, sim) = (&self.states[s.body as usize], &self.sims[s.body as usize]);
        let xf = pose.unwrap_or_else(|| sim.transform());
        let corners = self.polygons.first(shape);
        let direction = inv_rotate(xf.q, along);
        let turn = state.w() * dt;
        let distance = |i: usize| {
            let v = if s.count as usize > LANES { self.polygon(shape).v.get(i) } else { corners.corner(i) };
            let x = v.x - turn * (v.y - sim.local_center.y);
            let y = v.y + turn * (v.x - sim.local_center.x);
            x * direction.x + y * direction.y
        };
        let top = (1..s.count as usize).fold(distance(0), |top, i| max(top, distance(i)));
        top + s.radius + dot(xf.p - from + dt * state.v(), along)
    }

    fn face(&self, shape: i32, toward: V2) -> V2 {
        let s = &self.shapes[shape as usize];
        if s.count <= 1 {
            return toward;
        }
        let q = self.sims[s.body as usize].q;
        let normals = self.polygon(shape).n;
        let direction = inv_rotate(q, toward);
        let mut best = normals.get(0);
        for i in 1..s.count as usize {
            if dot(normals.get(i), direction) > dot(best, direction) {
                best = normals.get(i);
            }
        }
        rotate(q, best)
    }
}

impl ContactView<'_> {
    fn support(&self, neighbour: i32, contact: i32, obstacle: i32, origin: V2) -> Option<(V2, f32)> {
        let c = &self.contacts[contact as usize];
        let touch = self.contacts.touch(contact as usize);
        let normal = touch.normal;
        let up = self.bodies.face(neighbour, if c.shape_a == neighbour { normal } else { -normal });
        let top = self.bodies.reach(neighbour, up, origin, None, 0.0);
        if self.bodies.reach(obstacle, up, origin, None, 0.0) <= top + FLUSH_TOLERANCE {
            Some((up, top + min(min(0.0, touch.points[0].separation), touch.points[1].separation)))
        } else {
            None
        }
    }

    pub fn moving_shape(&self, contact: i32) -> i32 {
        let c = &self.contacts[contact as usize];
        if self.bodies.sims[c.body_a as usize].is_static() { c.shape_b } else { c.shape_a }
    }

    pub fn is_behind_another(
        &self,
        i: i32,
        (found, last): (&[StaticContact], &[i32]),
        results: &[u8],
        dt: f32,
        ignored: u8,
    ) -> bool {
        let c = &self.contacts[i as usize];
        let first = self.bodies.sims[c.body_a as usize].is_static();
        let (obstacle, shape) = if first { (c.shape_a, c.shape_b) } else { (c.shape_b, c.shape_a) };
        let normal = self.contacts.touch(i as usize).normal;
        let normal = if first { normal } else { -normal };
        let origin = self.bodies.sims[if first { c.body_b } else { c.body_a } as usize].c;
        let mut k = last[shape as usize];
        while k != -1 {
            let StaticContact { contact: j, previous } = found[k as usize];
            k = previous;
            if j == i || results[j as usize] & ignored != 0 {
                continue;
            }
            let other = &self.contacts[j as usize];
            let neighbour = if other.shape_a == shape { other.shape_b } else { other.shape_a };
            let near = self.bodies.reach(neighbour, normal, origin, None, 0.0);
            let far = self.bodies.reach(obstacle, normal, origin, None, 0.0);
            if near > far + FLUSH_TOLERANCE
                && let Some((up, level)) = self.support(neighbour, j, obstacle, origin)
                && -self.bodies.reach(shape, -up, origin, None, 0.0) >= level - FLUSH_TOLERANCE
                && -self.bodies.reach(shape, -up, origin, None, dt) >= level - SINKING_IN_ONE_STEP
            {
                return true;
            }
        }
        false
    }

    pub fn is_behind_touched_face(
        &self,
        obstacle: i32,
        shape: i32,
        static_tree: &BoxTree,
        pairs: &PairMap,
        start: Transform,
    ) -> bool {
        let bodies = &self.bodies;
        let origin = bodies.sim_of(shape).c;
        let mut behind = false;
        static_tree.visit(bodies.shapes[shape as usize].fat, |neighbour| {
            if behind || neighbour == obstacle {
                return;
            }
            let j = pairs.find(pair_key(shape, neighbour));
            if j == -1 || self.contacts[j as usize].flags & (TOUCHING | SENSOR | LEFT_OUT) != TOUCHING {
                return;
            }
            if let Some((up, level)) = self.support(neighbour, j, obstacle, origin) {
                let now = bodies.reach(shape, -up, origin, None, 0.0);
                let before = bodies.reach(shape, -up, origin, Some(start), 0.0);
                behind = max(now, before) <= SINKING_IN_ONE_STEP - level;
            }
        });
        behind
    }
}
