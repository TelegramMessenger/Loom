use crate::collision::{FACES_OF_B, FLUSH_TOLERANCE, SPECULATIVE_DISTANCE};
use crate::lanes::{F4, LANES, M4, transpose};
use crate::math::V2;
use crate::polygons::Corners;
use crate::touches::{Found, TouchPoint};
use crate::types::{BodySim, Shape};
use crate::wide_vector::V2W;

const CORNERS: usize = 4;

pub(crate) type BoxPair<'a> = [(&'a Corners, &'a BodySim); 2];

#[derive(Clone, Copy)]
struct BoxPoint {
    anchor_a: V2W,
    anchor_b: V2W,
    separation: F4,
    id: [u32; LANES],
}

pub(crate) struct BoxContacts {
    normal: V2W,
    gap_face: [u32; LANES],
    near: [M4; 2],
    points: [BoxPoint; 2],
}

#[derive(Clone, Copy)]
struct Edge {
    start: V2W,
    end: V2W,
    normal: V2W,
    first: [u32; LANES],
}

struct Boxes {
    corners: [V2W; CORNERS],
    normals: [V2W; CORNERS],
}

pub(crate) fn is_box(shape: &Shape) -> bool {
    shape.count == CORNERS as i32 && shape.radius == 0.0
}

#[inline(always)]
fn vectors(of: impl Fn(usize) -> V2) -> V2W {
    let [a, b, c, d] = [of(0), of(1), of(2), of(3)];
    V2W { x: F4([a.x, b.x, c.x, d.x]), y: F4([a.y, b.y, c.y, d.y]) }
}

impl Boxes {
    #[inline(always)]
    fn gather<'a>(of: impl Fn(usize) -> &'a Corners) -> Self {
        let [c0, c1, c2, c3] = [of(0), of(1), of(2), of(3)];
        let x = transpose([c0.x, c1.x, c2.x, c3.x]);
        let y = transpose([c0.y, c1.y, c2.y, c3.y]);
        let nx = transpose([c0.nx, c1.nx, c2.nx, c3.nx]);
        let ny = transpose([c0.ny, c1.ny, c2.ny, c3.ny]);
        Self {
            corners: [
                V2W { x: x[0], y: y[0] },
                V2W { x: x[1], y: y[1] },
                V2W { x: x[2], y: y[2] },
                V2W { x: x[3], y: y[3] },
            ],
            normals: [
                V2W { x: nx[0], y: ny[0] },
                V2W { x: nx[1], y: ny[1] },
                V2W { x: nx[2], y: ny[2] },
                V2W { x: nx[3], y: ny[3] },
            ],
        }
    }

    #[inline(always)]
    fn placed(&self, p: V2W, q: V2W) -> Self {
        Self {
            corners: [
                p + q.rotate(self.corners[0]),
                p + q.rotate(self.corners[1]),
                p + q.rotate(self.corners[2]),
                p + q.rotate(self.corners[3]),
            ],
            normals: [
                q.rotate(self.normals[0]),
                q.rotate(self.normals[1]),
                q.rotate(self.normals[2]),
                q.rotate(self.normals[3]),
            ],
        }
    }

    #[inline(always)]
    fn edge(&self, i: usize) -> Edge {
        Edge {
            start: self.corners[i],
            end: self.corners[(i + 1) % CORNERS],
            normal: self.normals[i],
            first: [i as u32; LANES],
        }
    }

    #[inline(always)]
    fn separation(&self, i: usize, other: &Self) -> F4 {
        let to = |j: usize| self.normals[i].dot(other.corners[j] - self.corners[i]);
        to(0).min(to(1)).min(to(2).min(to(3)))
    }

    #[inline(always)]
    fn farthest(&self, other: &Self) -> (Edge, F4) {
        let (mut best, mut most) = (self.edge(0), self.separation(0, other));
        for i in 1..CORNERS {
            let separation = self.separation(i, other);
            let better = M4::above(separation, most);
            (best, most) = (Edge::pick(better, self.edge(i), best), better.pick(separation, most));
        }
        (best, most)
    }

    #[inline(always)]
    fn facing(&self, normal: V2W) -> Edge {
        let mut best = self.edge(0);
        let mut least = normal.dot(self.normals[0]);
        for i in 1..CORNERS {
            let along = normal.dot(self.normals[i]);
            let better = M4::above(least, along);
            (best, least) = (Edge::pick(better, self.edge(i), best), better.pick(along, least));
        }
        best
    }
}

impl Edge {
    #[inline(always)]
    fn pick(at: M4, yes: Self, no: Self) -> Self {
        Self {
            start: V2W::pick(at, yes.start, no.start),
            end: V2W::pick(at, yes.end, no.end),
            normal: V2W::pick(at, yes.normal, no.normal),
            first: at.pick_bits(yes.first, no.first),
        }
    }

    #[inline(always)]
    fn second(&self) -> [u32; LANES] {
        [
            (self.first[0] + 1) & 3,
            (self.first[1] + 1) & 3,
            (self.first[2] + 1) & 3,
            (self.first[3] + 1) & 3,
        ]
    }
}

#[inline(always)]
fn ids(a: [u32; LANES], b: [u32; LANES]) -> [u32; LANES] {
    [a[0] << 8 | b[0], a[1] << 8 | b[1], a[2] << 8 | b[2], a[3] << 8 | b[3]]
}

#[repr(C, align(16))]
struct BoxInputs {
    center_a: V2W,
    center_b: V2W,
    qa: V2W,
    qb: V2W,
    local_a: V2W,
    local_b: V2W,
    a: Boxes,
    b: Boxes,
}

#[inline(never)]
fn gather_box_inputs(pairs: &[BoxPair; LANES]) -> BoxInputs {
    BoxInputs {
        center_a: vectors(|i| pairs[i][0].1.c),
        center_b: vectors(|i| pairs[i][1].1.c),
        qa: vectors(|i| pairs[i][0].1.q),
        qb: vectors(|i| pairs[i][1].1.q),
        local_a: vectors(|i| pairs[i][0].1.local_center),
        local_b: vectors(|i| pairs[i][1].1.local_center),
        a: Boxes::gather(|i| pairs[i][0].0),
        b: Boxes::gather(|i| pairs[i][1].0),
    }
}

#[inline(never)]
fn collide_boxes_wide(inputs: &BoxInputs) -> BoxContacts {
    let center_a = inputs.center_a;
    let center_b = inputs.center_b;
    let qa = inputs.qa;
    let qb = inputs.qb;
    let pa = center_a - qa.rotate(inputs.local_a);
    let pb = center_b - qb.rotate(inputs.local_b);
    let q = V2W { x: qa.x * qb.x + qa.y * qb.y, y: qa.x * qb.y - qa.y * qb.x };
    let a = &inputs.a;
    let b = inputs.b.placed(qa.rotate_back(pb - pa), q);
    let (edge_a, sep_a) = a.farthest(&b);
    let (edge_b, sep_b) = b.farthest(a);
    let reach = F4::splat(SPECULATIVE_DISTANCE);
    let (gap_a, gap_b) = (M4::above(sep_a, reach), M4::above(sep_b, reach));
    let eb_face = [
        edge_b.first[0] + FACES_OF_B,
        edge_b.first[1] + FACES_OF_B,
        edge_b.first[2] + FACES_OF_B,
        edge_b.first[3] + FACES_OF_B,
    ];
    let gap_face = gap_a.pick_bits(edge_a.first, eb_face);
    let gap_face = gap_a.either(gap_b).pick_bits(
        [gap_face[0] + 1, gap_face[1] + 1, gap_face[2] + 1, gap_face[3] + 1],
        [0; LANES],
    );
    let flip = M4::above(sep_b, F4::splat(FLUSH_TOLERANCE) + sep_a);
    let e1 = Edge::pick(flip, edge_b, edge_a);
    let e2 = Edge::pick(flip, a.facing(e1.normal), b.facing(e1.normal));
    let normal = e1.normal;
    let tangent = V2W { x: normal.y.flipped(), y: normal.x };
    let upper1 = (e1.end - e1.start).dot(tangent);
    let upper2 = (e2.start - e1.start).dot(tangent);
    let lower2 = (e2.end - e1.start).dot(tangent);
    let width = upper2 - lower2;
    let wide = M4::above(width, F4::splat(f32::EPSILON));
    let along = |t: F4| e2.end + t * (e2.start - e2.end);
    let cuts_lower = M4::above(F4::ZERO, lower2).both(wide);
    let cuts_upper = M4::above(upper2, upper1).both(wide);
    let lower = V2W::pick(cuts_lower, along((F4::ZERO - lower2) / width), e2.end);
    let upper = V2W::pick(cuts_upper, along((upper1 - lower2) / width), e2.start);
    let point = |at: V2W, id: [u32; LANES]| {
        let separation = (at - e1.start).dot(normal);
        let world = pa + qa.rotate(at + F4::splat(0.5) * (F4::ZERO - separation) * normal);
        BoxPoint { anchor_a: world - center_a, anchor_b: world - center_b, separation, id }
    };
    let low = point(lower, flip.pick_bits(ids(e2.second(), e1.first), ids(e1.first, e2.second())));
    let high = point(upper, flip.pick_bits(ids(e2.first, e1.second()), ids(e1.second(), e2.first)));
    let points = [BoxPoint::pick(flip, high, low), BoxPoint::pick(flip, low, high)];
    BoxContacts {
        normal: qa.rotate(V2W::pick(flip, V2W { x: -normal.x, y: -normal.y }, normal)),
        gap_face,
        near: [M4::at_most(points[0].separation, reach), M4::at_most(points[1].separation, reach)],
        points,
    }
}

pub(crate) fn collide_boxes(pairs: &[BoxPair; LANES]) -> BoxContacts {
    let inputs = gather_box_inputs(pairs);
    collide_boxes_wide(&inputs)
}

impl BoxContacts {
    #[inline(always)]
    pub fn found(&self, lane: usize) -> Result<Found, u8> {
        if let Some(face) = self.gap_face[lane].checked_sub(1) {
            return Err(face as u8);
        }
        let mut found = Found { normal: self.normal.get(lane), ..Found::default() };
        for (point, near) in self.points.iter().zip(&self.near) {
            if near.0[lane] != 0 {
                let place = TouchPoint {
                    anchor_a: point.anchor_a.get(lane),
                    anchor_b: point.anchor_b.get(lane),
                    separation: point.separation.0[lane],
                    ..TouchPoint::default()
                };
                found.add(place, point.id[lane]);
            }
        }
        Ok(found)
    }
}

impl BoxPoint {
    #[inline(always)]
    fn pick(at: M4, yes: Self, no: Self) -> Self {
        Self {
            anchor_a: V2W::pick(at, yes.anchor_a, no.anchor_a),
            anchor_b: V2W::pick(at, yes.anchor_b, no.anchor_b),
            separation: at.pick(yes.separation, no.separation),
            id: at.pick_bits(yes.id, no.id),
        }
    }
}

#[cfg(test)]
mod tests {
    use std::array::from_fn;

    use super::*;
    use crate::collision::{Poly, collide, has_gap};
    use crate::geometry::Geometry;
    use crate::math::inv_mul_transforms;

    fn numbers(mut seed: u32) -> impl FnMut(f32) -> f32 {
        move |range| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            ((seed >> 16) as f32 / 32768.0 - 1.0) * range
        }
    }

    #[test]
    fn four_box_pairs_at_once_match_one_pair_at_a_time() {
        let mut next = numbers(7);
        let (mut apart, mut single, mut double) = (0, 0, 0);
        for round in 0..4000 {
            let boxes: Vec<(Poly, Corners, BodySim)> = (0..2 * LANES)
                .map(|_| {
                    let hull = Geometry::rectangle(1.1 + next(0.9), 1.1 + next(0.9)).hull().unwrap();
                    let turn = if round % 3 == 0 { 0.0 } else { next(3.2) };
                    let mut sim = BodySim { q: V2::new(turn.cos(), turn.sin()), ..BodySim::default() };
                    (sim.c, sim.local_center) = (V2::new(next(1.2), next(1.2)), V2::new(next(0.2), next(0.2)));
                    (hull.poly(), Corners::of(&hull.poly()), sim)
                })
                .collect();
            let pairs: [BoxPair; LANES] = from_fn(|i| [2 * i, 2 * i + 1].map(|i| (&boxes[i].1, &boxes[i].2)));
            let found = collide_boxes(&pairs);
            for (lane, two) in boxes.chunks_exact(2).enumerate() {
                let ((a, corners_a, sim_a), (b, corners_b, sim_b)) = (&two[0], &two[1]);
                let (xf_a, xf_b) = (sim_a.transform(), sim_b.transform());
                let expected = collide(a, xf_a, b, xf_b);
                let (m, gap_face) = found.found(lane).map_or_else(|face| (Found::default(), Some(face)), |m| (m, None));
                assert_eq!(m, Found::new(&expected, sim_a.c, sim_b.c));
                let xf = inv_mul_transforms(xf_a, xf_b);
                let has_gap = |face| {
                    let count = CORNERS as i32;
                    has_gap((corners_a, count, 0.0), (corners_b, count, 0.0), xf, face)
                };
                assert!(gap_face.is_none_or(|face| m.count == 0 && has_gap(face)));
                for face in (0..4).chain(8..12) {
                    assert!(m.count == 0 || !has_gap(face));
                }
                match m.count {
                    0 => apart += 1,
                    1 => single += 1,
                    _ => double += 1,
                }
            }
        }
        assert!(apart > 1000 && single > 100 && double > 1000, "{apart} {single} {double}");
    }
}
