use crate::bounds::{Bounds, Ext, high, higher, low, lower};
use crate::clip::MorphTrack;
use loom_model_payload as payload;
use loom_scene_3d::Submesh;
use loom_terrain_particles::rig_math::{Vec3, add, length, scale};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Vertex {
    pub position: Vec3,
    pub normal: Vec3,
}

#[derive(Debug)]
struct Target {
    vertices: Vec<u32>,
    moves: Vec<Vec3>,
    turns: Vec<Vec3>,
}

#[derive(Debug)]
pub struct Morph {
    rest: Vec<f32>,
    targets: Vec<Target>,
    touched: Vec<u32>,
    dense: bool,
    count: usize,
}

impl Target {
    fn new(target: &payload::Target<'_>, mesh: &payload::Mesh<'_>) -> Self {
        let mut result = Self {
            vertices: Vec::new(),
            moves: Vec::new(),
            turns: Vec::new(),
        };
        let vector =
            |rows: &[[[u8; 4]; 3]], i: usize| rows.get(i).map(|v| v.map(f32::from_le_bytes));
        let (moves, turns) = (target.positions.rows(), target.normals.rows());
        for i in 0..moves.len().max(turns.len()) {
            let shift = vector(moves, i).unwrap_or_default();
            let turn = vector(turns, i).map(|turn| {
                let long = vector(mesh.normals.rows(), i).map_or(0.0, length);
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
        if result.vertices.len() == moves.len().max(turns.len()) {
            result.vertices = Vec::new();
        }
        result
    }
}

impl Morph {
    pub(crate) fn new(mesh: &payload::Mesh<'_>) -> Option<Self> {
        if mesh.targets.is_empty() {
            return None;
        }
        let targets: Vec<_> = mesh
            .targets
            .iter()
            .map(|target| Target::new(target, mesh))
            .collect();
        let dense = targets
            .iter()
            .any(|t| t.vertices.is_empty() && !t.moves.is_empty());
        let mut touched: Vec<u32> = targets
            .iter()
            .take_while(|_| !dense)
            .flat_map(|target| &target.vertices)
            .copied()
            .collect();
        touched.sort_unstable();
        touched.dedup();
        Some(Self {
            rest: mesh.morph_weights.floats().collect(),
            targets,
            touched,
            dense,
            count: mesh.positions.rows::<3>().len(),
        })
    }

    fn active(&self, weights: &[f32]) -> impl Iterator<Item = (&Target, f32)> {
        self.targets
            .iter()
            .zip(weights.iter().zip(&self.rest))
            .map(|(target, (weight, rest))| (target, weight - rest))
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
        let mut dense_passes = 0;
        for (target, change) in self.active(weights) {
            if target.vertices.is_empty() {
                for (vertex, &shift) in out.iter_mut().zip(&target.moves) {
                    vertex.position = add(vertex.position, scale(shift, change));
                }
                for (vertex, &turn) in out.iter_mut().zip(&target.turns) {
                    vertex.normal = add(vertex.normal, scale(turn, change));
                }
                dense_passes += usize::from(!target.turns.is_empty());
            } else {
                for (&v, &shift) in target.vertices.iter().zip(&target.moves) {
                    let vertex = &mut out[v as usize];
                    vertex.position = add(vertex.position, scale(shift, change));
                }
                for (&v, &turn) in target.vertices.iter().zip(&target.turns) {
                    let vertex = &mut out[v as usize];
                    vertex.normal = add(vertex.normal, scale(turn, change));
                }
            }
        }
        let normalize = |v: &mut Vertex, i: usize, passes: usize| {
            for _ in 0..passes {
                let long = length(v.normal);
                if long == 1.0 {
                    break;
                }
                v.normal = if long > 1e-6 && long.is_finite() {
                    v.normal.map(|n| n / long)
                } else {
                    base.normals[i]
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
        if dense_passes != 0 {
            for (i, vertex) in out.iter_mut().enumerate() {
                normalize(vertex, i, dense_passes);
            }
        }
        true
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
