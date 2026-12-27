use crate::blend::{mix3, slerp};
use crate::bounds::{higher, lower};
use loom_model_payload as payload;
use loom_terrain_particles::rig::LocalPose;
use std::collections::HashMap;

#[derive(Debug, Default)]
struct Channel<const N: usize> {
    joints: Vec<u16>,
    rows_per_block: usize,
    blocks: Vec<Box<[[f32; N]]>>,
}

impl<const N: usize> Channel<N> {
    fn new<'a>(
        tracks: &[&'a payload::Track<'a>],
        keys: usize,
        read: fn(&'a payload::Track<'a>) -> payload::Words<'a>,
    ) -> Self {
        let used: Vec<_> = tracks
            .iter()
            .map(|track| (track.joint as u16, read(track).rows::<N>()))
            .filter(|(_, rows)| !rows.is_empty())
            .collect();
        if used.is_empty() {
            return Self::default();
        }
        let rows_per_block = (512 / used.len()).max(1);
        let mut blocks = Vec::with_capacity(keys.div_ceil(rows_per_block));
        for first in (0..keys).step_by(rows_per_block) {
            let count = rows_per_block.min(keys - first);
            let mut values = Vec::with_capacity(count * used.len());
            for key in first..first + count {
                values.extend(
                    used.iter()
                        .map(|(_, rows)| rows[key].map(f32::from_le_bytes)),
                );
            }
            blocks.push(values.into_boxed_slice());
        }
        Self {
            joints: used.iter().map(|(joint, _)| *joint).collect(),
            rows_per_block,
            blocks,
        }
    }

    fn values(&self, key: usize) -> &[[f32; N]] {
        if self.joints.is_empty() {
            return &[];
        }
        let block = &self.blocks[key / self.rows_per_block];
        let width = self.joints.len();
        let start = (key % self.rows_per_block) * width;
        &block[start..start + width]
    }

    fn apply(
        &self,
        at: Segment,
        includes: impl Fn(usize) -> bool,
        joined: impl Fn([f32; N], [f32; N], f32) -> [f32; N],
        mut write: impl FnMut(usize, [f32; N]),
    ) {
        if self.joints.is_empty() {
            return;
        }
        let a = self.values(at.from);
        if at.from == at.to {
            for (&joint, &v) in self.joints.iter().zip(a) {
                let joint = usize::from(joint);
                if includes(joint) {
                    write(joint, v);
                }
            }
        } else {
            let b = self.values(at.to);
            let share = at.share;
            for ((&joint, &va), &vb) in self.joints.iter().zip(a).zip(b) {
                let joint = usize::from(joint);
                if includes(joint) {
                    write(joint, joined(va, vb, share));
                }
            }
        }
    }
}

#[derive(Debug)]
struct Group {
    times: Vec<f32>,
    joints: Vec<u16>,
    rotations: Channel<4>,
    translations: Channel<3>,
    scales: Channel<3>,
}

#[derive(Debug)]
pub struct Clip {
    duration: f32,
    groups: Vec<Group>,
    pub(crate) morphs: Vec<MorphTrack>,
}

impl Clip {
    pub(crate) fn new(
        clip: Option<&payload::Clip<'_>>,
        morphs: Option<&payload::MorphClip<'_>>,
    ) -> Self {
        let mut by_times: HashMap<&[u8], usize> = HashMap::new();
        let mut members: Vec<Vec<&payload::Track<'_>>> = Vec::new();
        for track in clip.map_or(&[][..], |clip| &clip.tracks) {
            let group = *by_times
                .entry(track.times.little_endian_bytes())
                .or_insert(members.len());
            if group == members.len() {
                members.push(Vec::new());
            }
            members[group].push(track);
        }
        Self {
            duration: higher(
                clip.map_or(0.0, |clip| clip.duration),
                morphs.map_or(0.0, |clip| clip.duration),
            ),
            groups: members
                .iter()
                .map(|tracks| {
                    let times: Vec<f32> = tracks[0].times.floats().collect();
                    Group {
                        joints: tracks.iter().map(|track| track.joint as u16).collect(),
                        rotations: Channel::new(tracks, times.len(), |track| track.rotations),
                        translations: Channel::new(tracks, times.len(), |track| track.translations),
                        scales: Channel::new(tracks, times.len(), |track| track.scales),
                        times,
                    }
                })
                .collect(),
            morphs: morphs
                .map_or(&[][..], |clip| &clip.tracks)
                .iter()
                .map(|track| MorphTrack {
                    submesh: track.mesh as usize,
                    times: track.times.floats().collect(),
                    weights: track.weights.floats().collect(),
                })
                .collect(),
        }
    }

    pub fn from_keys(
        tracks: impl ExactSizeIterator<Item = (u32, usize, u32)>,
        mut data: &[[u8; 4]],
    ) -> Option<Self> {
        if tracks.len() > u16::MAX as usize {
            return None;
        }
        let mut clip = payload::Clip {
            name: "",
            duration: 0.0,
            tracks: Vec::with_capacity(tracks.len()),
            events: Vec::new(),
        };
        for (joint, keys, flags) in tracks {
            if joint > u16::MAX as u32 || keys == 0 || !(1..=7).contains(&flags) {
                return None;
            }
            let mut take = |width: usize| {
                let (words, tail) = data.split_at_checked(keys.checked_mul(width)?)?;
                data = tail;
                Some(payload::Words::from_little_endian_words(words))
            };
            clip.tracks.push(payload::Track {
                joint,
                times: take(1)?,
                translations: take(if flags & 1 != 0 { 3 } else { 0 })?,
                rotations: take(if flags & 2 != 0 { 4 } else { 0 })?,
                scales: take(if flags & 4 != 0 { 3 } else { 0 })?,
            });
        }
        data.is_empty().then(|| Self::new(Some(&clip), None))
    }

    pub fn track(&self, joint: u16, mut write: impl FnMut(f32, LocalPose)) -> bool {
        let Some(group) = self.groups.iter().find(|g| g.joints.contains(&joint)) else {
            return false;
        };
        let row = |joints: &[u16]| joints.iter().position(|&id| id == joint);
        let t = row(&group.translations.joints);
        let r = row(&group.rotations.joints);
        let s = row(&group.scales.joints);
        for (k, &time) in group.times.iter().enumerate() {
            let mut pose = LocalPose::default();
            if let Some(i) = t {
                pose.translation = group.translations.values(k)[i];
            }
            if let Some(i) = r {
                pose.rotation = group.rotations.values(k)[i];
            }
            if let Some(i) = s {
                pose.scale = group.scales.values(k)[i];
            }
            write(time, pose);
        }
        true
    }

    pub fn fits(&self, count: usize) -> bool {
        self.joints().all(|i| i < count)
    }

    pub fn duration(&self) -> f32 {
        self.duration
    }

    pub fn joints(&self) -> impl Iterator<Item = usize> {
        self.groups
            .iter()
            .flat_map(|group| &group.joints)
            .map(|&joint| usize::from(joint))
    }

    pub(crate) fn sample(&self, time: f32, pose: &mut [LocalPose]) {
        self.write(pose, |group| segment(&group.times, time), |_| true);
    }

    pub(crate) fn first(&self, pose: &mut [LocalPose]) {
        self.write(pose, |_| Segment::key(0), |_| true);
    }

    pub(crate) fn sample_masked(
        &self,
        time: f32,
        pose: &mut [LocalPose],
        includes: impl Fn(usize) -> bool,
    ) {
        self.write(pose, |group| segment(&group.times, time), includes);
    }

    fn write(
        &self,
        pose: &mut [LocalPose],
        at: impl Fn(&Group) -> Segment,
        includes: impl Fn(usize) -> bool,
    ) {
        for group in &self.groups {
            let at = at(group);
            group.rotations.apply(at, &includes, slerp, |joint, rotation| {
                pose[joint].rotation = rotation;
            });
            group.translations.apply(at, &includes, mix3, |joint, translation| {
                pose[joint].translation = translation;
            });
            group.scales.apply(at, &includes, mix3, |joint, scale| {
                pose[joint].scale = scale;
            });
        }
    }
}

#[derive(Clone, Copy)]
pub(crate) struct Segment {
    from: usize,
    to: usize,
    share: f32,
}

impl Segment {
    fn key(at: usize) -> Self {
        Self {
            from: at,
            to: at,
            share: 0.0,
        }
    }
}

pub fn interval(times: &[f32], time: f32) -> (usize, usize, f32) {
    if times.is_empty() {
        return (0, 0, 0.0);
    }
    let at = segment(times, time);
    (at.from, at.to, at.share)
}

fn segment(times: &[f32], time: f32) -> Segment {
    let last = times.len() - 1;
    if last == 0 || time <= times[0] {
        return Segment::key(0);
    }
    if time >= times[last] {
        return Segment::key(last);
    }
    let from = times.partition_point(|&t| t <= time).max(1) - 1;
    let span = times[from + 1] - times[from];
    let share = if span > 1e-7 {
        higher(0.0, lower(1.0, (time - times[from]) / span))
    } else {
        0.0
    };
    Segment {
        from,
        to: from + 1,
        share,
    }
}

#[derive(Debug)]
pub(crate) struct MorphTrack {
    pub submesh: usize,
    times: Vec<f32>,
    weights: Vec<f32>,
}

impl MorphTrack {
    pub fn at(&self, time: f32) -> impl Iterator<Item = f32> {
        let Segment { from, to, share } = segment(&self.times, time);
        self.key(from)
            .iter()
            .zip(self.key(to))
            .map(move |(&from, &to)| {
                if share > 0.0 {
                    from + (to - from) * share
                } else {
                    from
                }
            })
    }

    pub fn key(&self, key: usize) -> &[f32] {
        let targets = self.weights.len() / self.times.len();
        &self.weights[key * targets..][..targets]
    }
}
