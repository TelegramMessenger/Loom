use crate::bounds::{Bounds, Ext, high, higher, low, lower};
use crate::clip::MorphTrack;
use loom_model_payload as payload;
use loom_scene_3d::Submesh;
use loom_terrain_particles::rig_math::{Vec3, add, length, scale};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Vertex {
    pub position: Vec3,
    pub normal: Vec3,
}

#[derive(Debug)]
pub struct Target {
    count: usize,
    vertices: Vec<u32>,
    moves: Vec<Vec3>,
    turns: Vec<Vec3>,
}

#[derive(Debug)]
pub struct Morph {
    rest: Vec<f32>,
    targets: Vec<Arc<Target>>,
    touched: Vec<u32>,
    dense: bool,
    count: usize,
}

impl Target {
    fn new(target: &payload::Target<'_>, mesh: &payload::Mesh<'_>) -> Self {
        let vector =
            |rows: &[[[u8; 4]; 3]], i: usize| rows.get(i).map(|v| v.map(f32::from_le_bytes));
        let rows = target
            .positions
            .rows::<3>()
            .len()
            .max(target.normals.rows::<3>().len());
        Self::collect(mesh.positions.rows::<3>().len(), rows, |i| {
            (
                vector(target.positions.rows(), i),
                vector(target.normals.rows(), i),
                vector(mesh.normals.rows(), i),
            )
        })
    }

    pub fn from_deltas(
        count: usize,
        positions: &[Vec3],
        normals: &[Vec3],
        base: &[Vec3],
    ) -> Option<Self> {
        if count > u32::MAX as usize
            || (!positions.is_empty() && positions.len() != count)
            || (!normals.is_empty() && (normals.len() != count || base.len() != count))
        {
            return None;
        }
        Some(Self::collect(
            count,
            positions.len().max(normals.len()),
            |i| {
                (
                    positions.get(i).copied(),
                    normals.get(i).copied(),
                    base.get(i).copied(),
                )
            },
        ))
    }

    fn collect(
        count: usize,
        rows: usize,
        get: impl Fn(usize) -> (Option<Vec3>, Option<Vec3>, Option<Vec3>),
    ) -> Self {
        let mut result = Self {
            count,
            vertices: Vec::new(),
            moves: Vec::new(),
            turns: Vec::new(),
        };
        for i in 0..rows {
            let (shift, turn, normal) = get(i);
            let shift = shift.unwrap_or_default();
            let turn = turn.map(|turn| {
                let long = normal.map_or(0.0, length);
                if long > 1e-6 {
                    turn.map(|v| v / long)
                } else {
                    [0.0; 3]
                }
            });
            if shift != [0.0; 3] || turn.is_some_and(|turn| turn != [0.0; 3]) {
                result.vertices.push(i as u32);
                result.moves.push(shift);
                result.turns.extend(turn);
            }
        }
        if result.vertices.len() == count {
            result.vertices = Vec::new();
        }
        result
    }

    pub fn deltas(&self) -> impl ExactSizeIterator<Item = (u32, Vec3, Vec3)> + '_ {
        self.moves.iter().enumerate().map(|(i, &v)| {
            (
                self.vertices.get(i).copied().unwrap_or(i as u32),
                v,
                self.turns.get(i).copied().unwrap_or_default(),
            )
        })
    }
}

pub trait MorphVertex: Copy {
    fn position(&mut self) -> &mut Vec3;
    fn normal(&mut self) -> &mut Vec3;
}

impl MorphVertex for Vertex {
    fn position(&mut self) -> &mut Vec3 {
        &mut self.position
    }
    fn normal(&mut self) -> &mut Vec3 {
        &mut self.normal
    }
}

impl Morph {
    pub(crate) fn new(mesh: &payload::Mesh<'_>) -> Option<Self> {
        if mesh.targets.is_empty() {
            return None;
        }
        let targets = mesh
            .targets
            .iter()
            .map(|target| Arc::new(Target::new(target, mesh)))
            .collect();
        Self::from_targets(mesh.morph_weights.floats().collect(), targets)
    }

    pub fn from_targets(rest: Vec<f32>, targets: Vec<Arc<Target>>) -> Option<Self> {
        let count = targets.first()?.count;
        if rest.len() != targets.len() || targets.iter().any(|target| target.count != count) {
            return None;
        }
        let dense = targets
            .iter()
            .any(|t| t.vertices.is_empty() && !t.moves.is_empty());
        let mut touched = Vec::new();
        if !dense && targets.iter().any(|t| !t.vertices.is_empty()) {
            let mut marks = vec![false; count];
            for target in &targets {
                for &v in &target.vertices {
                    marks[v as usize] = true;
                }
            }
            touched.extend((0..count).filter(|&i| marks[i]).map(|i| i as u32));
        }
        Some(Self {
            rest,
            targets,
            touched,
            dense,
            count,
        })
    }

    pub fn touched_count(&self) -> usize {
        if self.dense {
            self.count
        } else {
            self.touched.len()
        }
    }

    fn active(&self, weights: &[f32]) -> impl Iterator<Item = (&Target, f32)> {
        self.targets
            .iter()
            .zip(weights.iter().zip(&self.rest))
            .map(|(target, (weight, rest))| (target.as_ref(), weight - rest))
            .filter(|(target, change)| *change != 0.0 && !target.moves.is_empty())
    }

    pub fn moves(&self, weights: &[f32]) -> bool {
        weights.len() == self.rest.len() && self.active(weights).next().is_some()
    }

    pub fn apply(&self, weights: &[f32], base: &Submesh<'_>, out: &mut Vec<Vertex>) -> bool {
        if base.positions.len() != self.count
            || base.normals.len() != self.count
            || !self.moves(weights)
        {
            return false;
        }
        let source = |i: usize| Vertex {
            position: base.positions[i],
            normal: base.normals[i],
        };
        if !self.dense && out.len() == base.positions.len() {
            for &v in &self.touched {
                out[v as usize] = source(v as usize);
            }
        } else {
            out.clear();
            out.extend((0..base.positions.len()).map(source));
        }
        self.deform(weights, out, |i| base.normals[i]);
        true
    }

    pub fn apply_into<V: MorphVertex>(&self, weights: &[f32], base: &[V], out: &mut [V]) -> bool {
        if base.len() != self.count || out.len() != self.count || !self.moves(weights) {
            return false;
        }
        if self.dense {
            out.copy_from_slice(base);
        } else {
            for &i in &self.touched {
                out[i as usize] = base[i as usize];
            }
        }
        self.deform(weights, out, |i| {
            let mut v = base[i];
            *v.normal()
        });
        true
    }

    fn deform<V: MorphVertex>(
        &self,
        weights: &[f32],
        out: &mut [V],
        base_normal: impl Fn(usize) -> Vec3,
    ) {
        let mut dense_passes = 0;
        for (target, change) in self.active(weights) {
            let shift = |vertex: &mut V, delta| {
                let p = vertex.position();
                *p = add(*p, scale(delta, change));
            };
            let update = |vertex: &mut V, (&delta, &turn): (&Vec3, &Vec3)| {
                shift(vertex, delta);
                let n = vertex.normal();
                *n = add(*n, scale(turn, change));
            };
            let pairs = target.moves.iter().zip(&target.turns);
            if target.vertices.is_empty() {
                if target.turns.is_empty() {
                    for (vertex, &delta) in out.iter_mut().zip(&target.moves) {
                        shift(vertex, delta);
                    }
                } else {
                    for (vertex, pair) in out.iter_mut().zip(pairs) {
                        update(vertex, pair);
                    }
                    dense_passes += 1;
                }
            } else if target.turns.is_empty() {
                for (&v, &delta) in target.vertices.iter().zip(&target.moves) {
                    shift(&mut out[v as usize], delta);
                }
            } else {
                for (&v, pair) in target.vertices.iter().zip(pairs) {
                    update(&mut out[v as usize], pair);
                }
            }
        }
        let normalize = |v: &mut V, i: usize, passes: usize| {
            let normal = v.normal();
            for _ in 0..passes {
                let long = length(*normal);
                if passes > 1 && long == 1.0 {
                    break;
                }
                *normal = if long > 1e-6 && long.is_finite() {
                    normal.map(|n| n / long)
                } else {
                    base_normal(i)
                };
            }
        };
        for (target, _) in self
            .active(weights)
            .filter(|(target, _)| !target.turns.is_empty())
        {
            for &v in &target.vertices {
                normalize(&mut out[v as usize], v as usize, 1);
            }
        }
        if dense_passes <= 4 {
            for _ in 0..dense_passes {
                for (i, vertex) in out.iter_mut().enumerate() {
                    normalize(vertex, i, 1);
                }
            }
        } else {
            for (i, vertex) in out.iter_mut().enumerate() {
                normalize(vertex, i, dense_passes);
            }
        }
    }
}

pub(crate) struct Reach(Vec<Bounds>);

impl Reach {
    pub fn all(model: &payload::Model<'_>) -> Vec<Option<Self>> {
        let mut ranges: Vec<Vec<[f32; 2]>> = model
            .meshes()
            .iter()
            .map(|mesh| mesh.morph_weights.floats().map(|w| [w, w]).collect())
            .collect();
        for track in model.morph_clips().iter().flat_map(|clip| &clip.tracks) {
            let ranges = &mut ranges[track.mesh as usize];
            let targets = ranges.len();
            for (i, weight) in track.weights.floats().enumerate() {
                let [lo, hi] = ranges[i % targets];
                ranges[i % targets] = [lower(lo, weight), higher(hi, weight)];
            }
        }
        model
            .meshes()
            .iter()
            .zip(ranges)
            .map(|(mesh, ranges)| Self::new(mesh, &ranges))
            .collect()
    }

    fn new(mesh: &payload::Mesh<'_>, ranges: &[[f32; 2]]) -> Option<Self> {
        if ranges.iter().all(|[lo, hi]| lo == hi) {
            return None;
        }
        let mut reach = vec![Bounds::ZERO; mesh.positions.rows::<3>().len()];
        for ((target, range), rest) in mesh
            .targets
            .iter()
            .zip(ranges)
            .zip(mesh.morph_weights.floats())
        {
            let [from, to] = range.map(|v| v - rest);
            if from == to {
                continue;
            }
            for (reach, shift) in reach.iter_mut().zip(target.positions.rows()) {
                let shift = shift.map(f32::from_le_bytes);
                let (a, b) = (scale(shift, from), scale(shift, to));
                reach.lo = add(reach.lo, low(a, b));
                reach.hi = add(reach.hi, high(a, b));
            }
        }
        Some(Self(reach))
    }

    pub fn around(&self, vertex: usize, position: Vec3) -> Bounds {
        Bounds {
            lo: add(position, self.0[vertex].lo),
            hi: add(position, self.0[vertex].hi),
        }
    }
}

#[derive(Debug)]
pub(crate) struct Layout {
    pub starts: Vec<usize>,
    pub rest: Vec<f32>,
    joints: Vec<Option<usize>>,
}

impl Layout {
    pub fn new(meshes: &[payload::Mesh<'_>], joint_count: usize) -> Self {
        let mut starts = vec![0];
        let mut rest = Vec::new();
        for mesh in meshes {
            rest.extend(mesh.morph_weights.floats());
            starts.push(rest.len());
        }
        Self {
            starts,
            rest,
            joints: meshes
                .iter()
                .map(|mesh| heaviest_joint(mesh, joint_count))
                .collect(),
        }
    }

    pub fn pose(&self, tracks: &[MorphTrack], time: f32, weights: &mut [f32]) {
        weights.copy_from_slice(&self.rest);
        for track in tracks {
            for (weight, value) in weights[self.starts[track.submesh]..]
                .iter_mut()
                .zip(track.at(time))
            {
                *weight = value;
            }
        }
    }

    pub fn joint(&self, track: &MorphTrack) -> Option<usize> {
        self.joints[track.submesh]
    }
}

fn heaviest_joint(mesh: &payload::Mesh<'_>, joint_count: usize) -> Option<usize> {
    if mesh.targets.is_empty() {
        return None;
    }
    let mut totals = vec![0.0; joint_count];
    for (joint, weight) in mesh.joint_indices.iter().zip(mesh.joint_weights.floats()) {
        totals[usize::from(u16::from_le_bytes(*joint))] += weight;
    }
    let mut best = None;
    for (joint, &total) in totals.iter().enumerate() {
        if total > best.map_or(0.0, |best: usize| totals[best]) {
            best = Some(joint);
        }
    }
    best
}
