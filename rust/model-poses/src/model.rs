use crate::bounds::{Bounds, Ext, high, low, magnitude};
use crate::clip::Clip;
use crate::morph::{Layout, Morph, Reach};
use loom_model_payload::{self as payload, Error, clip_key};
use loom_scene_3d::{ModelAsset, Trust};
use loom_terrain_particles::rig::LocalPose;
use loom_terrain_particles::rig_math::{
    Mat4, Vec3, dot, length, multiply, point, sub, translation,
};
use loom_terrain_particles::skeleton::Skeleton;
use std::collections::{HashMap, HashSet};
use std::ops::Range;

const FARTHEST_POSITION: f32 = 1e9;
const BOUND_SAMPLES: usize = 8;

pub struct Model<'a> {
    asset: ModelAsset<'a>,
    morphs: Vec<Option<Morph>>,
    clips: Vec<Clip>,
    clip_names: HashMap<String, usize>,
    bind: Vec<LocalPose>,
    inverse_bind: Vec<Mat4>,
    pub(crate) layout: Layout,
    bind_bounds: Bounds,
    bounds: Bounds,
}

impl<'a> Model<'a> {
    pub fn new(model: &payload::Model<'a>, trust: Trust) -> Result<Self, Error> {
        let too_far = |v: f32| v.abs() > FARTHEST_POSITION;
        if model
            .meshes()
            .iter()
            .any(|mesh| mesh.positions.floats().any(too_far))
        {
            return Err(Error::LimitExceeded);
        }
        let joints = model.joints();
        let transforms: Vec<[f32; 26]> = joints
            .iter()
            .map(|joint| joint.transform.rows()[0].map(f32::from_le_bytes))
            .collect();
        let bind = transforms
            .iter()
            .map(|t| LocalPose {
                translation: std::array::from_fn(|i| t[i]),
                rotation: std::array::from_fn(|i| t[3 + i]),
                scale: std::array::from_fn(|i| t[7 + i]),
            })
            .collect();
        let inverse_bind = transforms
            .iter()
            .map(|t| {
                std::array::from_fn(|column| std::array::from_fn(|row| t[10 + column * 4 + row]))
            })
            .collect();
        let reaches = Reach::all(model);
        let asset = ModelAsset::prepare_with_bounds(model, trust, |mesh, i, p| {
            reaches[mesh]
                .as_ref()
                .map_or(Bounds { lo: p, hi: p }, |reach| reach.around(i, p))
        })?;
        let bind_bounds = asset.bounds.unwrap_or(Bounds::EMPTY);
        let mut result = Self {
            asset,
            morphs: model.meshes().iter().map(Morph::new).collect(),
            clips: Vec::with_capacity(model.clips().len()),
            clip_names: HashMap::new(),
            bind,
            inverse_bind,
            layout: Layout::new(model.meshes(), joints.len()),
            bind_bounds,
            bounds: bind_bounds,
        };
        result.add_clips(model);
        if !joints.is_empty() && !result.clips.is_empty() {
            result.bounds = result.animated_bounds(&reaches);
        }
        Ok(result)
    }

    fn add_clips(&mut self, model: &payload::Model<'_>) {
        let morphs: HashMap<_, _> = model
            .morph_clips()
            .iter()
            .map(|clip| (clip_key(clip.name), clip))
            .collect();
        let with_joints: HashSet<_> = model
            .clips()
            .iter()
            .map(|clip| clip_key(clip.name))
            .collect();
        let named = model.clips().iter().map(|clip| {
            let key = clip_key(clip.name);
            let morph = morphs.get(&key).copied();
            (key, Clip::new(Some(clip), morph))
        });
        let others = model
            .morph_clips()
            .iter()
            .map(|clip| (clip_key(clip.name), clip))
            .filter(|(key, _)| !with_joints.contains(key))
            .map(|(key, clip)| (key, Clip::new(None, Some(clip))));
        for (key, clip) in named.chain(others) {
            self.clip_names.insert(key.into_owned(), self.clips.len());
            self.clips.push(clip);
        }
    }

    pub fn asset(&self) -> &ModelAsset<'a> {
        &self.asset
    }

    pub fn morph(&self, mesh: usize) -> Option<&Morph> {
        self.morphs.get(mesh)?.as_ref()
    }

    pub fn clips(&self) -> &[Clip] {
        &self.clips
    }

    pub fn clip(&self, name: &str) -> Option<usize> {
        self.clip_names.get(&*clip_key(name)).copied()
    }

    pub fn joint(&self, name: &str) -> Option<usize> {
        self.asset.joint(name)
    }

    pub fn bind(&self) -> &[LocalPose] {
        &self.bind
    }

    pub fn skeleton(&self) -> &Skeleton {
        self.asset.skeleton()
    }

    pub fn bind_bounds(&self) -> Bounds {
        self.bind_bounds
    }

    pub fn bounds(&self) -> Bounds {
        self.bounds
    }

    pub(crate) fn subtree(&self, joint: usize) -> Range<usize> {
        if joint < self.bind.len() {
            self.skeleton().subtree(joint)
        } else {
            0..0
        }
    }

    pub(crate) fn rank(&self, joint: usize) -> usize {
        self.skeleton().subtree(joint).start
    }

    pub fn compose(&self, local: &[LocalPose], global: &mut [Mat4]) {
        self.skeleton().compose(0..self.bind.len(), local, global);
    }

    pub fn skin(&self, global: &[Mat4], skin: &mut [Mat4]) {
        for ((skin, global), inverse) in skin.iter_mut().zip(global).zip(&self.inverse_bind) {
            *skin = multiply(*global, *inverse);
        }
    }

    pub fn posed_bounds(&self, skin: &[Mat4], hidden: impl Fn(usize) -> bool) -> Option<Bounds> {
        if skin.len() != self.bind.len() {
            return None;
        }
        let mut bounds = Bounds::EMPTY;
        for (_, submesh) in self
            .asset
            .meshes
            .iter()
            .enumerate()
            .filter(|(i, _)| !hidden(*i))
        {
            if submesh.joints.is_empty() {
                bounds.add(submesh.bounds);
                continue;
            }
            for (joint, matrix) in skin.iter().enumerate() {
                if let Some(Some(part)) = submesh.rank_bounds().get(self.rank(joint)) {
                    bounds.add(part.placed(*matrix));
                }
            }
        }
        (bounds.lo[0] <= bounds.hi[0]).then_some(bounds)
    }

    fn animated_bounds(&self, reaches: &[Option<Reach>]) -> Bounds {
        let count = self.bind.len();
        let mut global = vec![[[0.0; 4]; 4]; count];
        self.compose(&self.bind, &mut global);
        let places: Vec<Vec3> = global.iter().map(|m| translation(*m)).collect();
        let mut radii = vec![-1.0_f32; count];
        let (mut least, mut most, mut card_reach) = (1.0_f32, 1.0_f32, 0.0_f32);
        for (submesh, reach) in self
            .asset
            .meshes
            .iter()
            .zip(reaches)
            .filter(|(submesh, _)| !submesh.joints.is_empty())
        {
            for (i, &position) in submesh.positions.iter().enumerate() {
                let [x, y, z, w] = submesh.weights[i];
                let sum = x + y + z + w;
                (least, most) = (least.min(sum), most.max(sum));
                if let Some(&card) = submesh.cards.get(i) {
                    let [x, y] = [card, card >> 16].map(|v| f32::from(v as u16 as i16) / 1024.0);
                    card_reach = card_reach.max((x * x + y * y).sqrt());
                }
                for (joint, weight) in submesh.joints[i * 4..][..4].iter().zip(submesh.weights[i]) {
                    if weight > 0.0 {
                        let joint = usize::from(u16::from_le_bytes(*joint));
                        let far = match reach {
                            None => sub(position, places[joint]),
                            Some(reach) => {
                                let b = reach.around(i, position);
                                let size = |v| sub(v, places[joint]).map(magnitude);
                                high(size(b.lo), size(b.hi))
                            }
                        };
                        radii[joint] = radii[joint].max(dot(far, far));
                    }
                }
            }
        }
        for radius in radii.iter_mut().filter(|radius| **radius > 0.0) {
            *radius = radius.sqrt();
        }
        let (mut bounds, mut cards) = (self.bind_bounds, self.bind_bounds);
        let mut local = self.bind.clone();
        for clip in &self.clips {
            for step in 0..=BOUND_SAMPLES {
                local.copy_from_slice(&self.bind);
                clip.sample(
                    clip.duration() * step as f32 / BOUND_SAMPLES as f32,
                    &mut local,
                );
                self.compose(&local, &mut global);
                for &joint in self.skeleton().order() {
                    let m = global[joint];
                    let radius = radii[joint];
                    if card_reach > 0.0 {
                        let [x, y, z] = [m[0], m[1], m[2]].map(|[x, y, z, _]| length([x, y, z]));
                        cards.add(Bounds::around(
                            translation(m),
                            [x.max(y).max(z) * radius.max(0.0); 3],
                        ));
                    }
                    if radius >= 0.0 {
                        let skin = multiply(m, self.inverse_bind[joint]);
                        let reach = std::array::from_fn(|i| {
                            length([skin[0][i], skin[1][i], skin[2][i]]) * radius
                        });
                        bounds.add(Bounds::around(point(skin, places[joint]), reach));
                    }
                }
            }
        }
        if least != 1.0 || most != 1.0 {
            let by = |v: Vec3, k: f32| v.map(|v| v * k);
            bounds = Bounds {
                lo: low(by(bounds.lo, least), by(bounds.lo, most)),
                hi: high(by(bounds.hi, least), by(bounds.hi, most)),
            };
        }
        if card_reach > 0.0 {
            let mut wider = cards;
            wider.add(bounds.wider(card_reach));
            bounds = wider;
        }
        bounds
    }
}
