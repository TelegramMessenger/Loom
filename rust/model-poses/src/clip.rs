use crate::blend::{mix, slerp};
use crate::bounds::{higher, lower};
use loom_model_payload as payload;
use loom_terrain_particles::rig::LocalPose;
use std::collections::HashMap;

#[derive(Debug, Default)]
struct Channel<const N: usize> {
    joints: Vec<u16>,
    values: Vec<[f32; N]>,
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
        let rows = 0..if used.is_empty() { 0 } else { keys };
        Self {
            joints: used.iter().map(|(joint, _)| *joint).collect(),
            values: rows
                .flat_map(|key| {
                    used.iter()
                        .map(move |(_, rows)| rows[key].map(f32::from_le_bytes))
                })
                .collect(),
        }
    }

    fn row(&self, key: usize) -> impl Iterator<Item = (usize, [f32; N])> {
        let width = self.joints.len();
        let row = &self.values[key * width..][..width];
        self.joints
            .iter()
            .map(|&joint| usize::from(joint))
            .zip(row.iter().copied())
    }

    fn sample(
        &self,
        at: Segment,
        joined: impl Fn([f32; N], [f32; N], f32) -> [f32; N],
    ) -> impl Iterator<Item = (usize, [f32; N])> {
        self.row(at.from)
            .zip(self.row(at.to))
            .map(move |((joint, a), (_, b))| {
                (
                    joint,
                    if at.from == at.to {
                        a
                    } else {
                        joined(a, b, at.share)
                    },
                )
            })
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
        let mut by_times: HashMap<Vec<u32>, usize> = HashMap::new();
        let mut members: Vec<Vec<&payload::Track<'_>>> = Vec::new();
        for track in clip.map_or(&[][..], |clip| &clip.tracks) {
            let group = *by_times
                .entry(track.times.integers().collect())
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

    pub fn duration(&self) -> f32 {
        self.duration
    }

    pub(crate) fn joints(&self) -> impl Iterator<Item = usize> {
        self.groups
            .iter()
            .flat_map(|group| &group.joints)
            .map(|&joint| usize::from(joint))
    }

    pub(crate) fn sample(&self, time: f32, pose: &mut [LocalPose]) {
        self.write(pose, |group| segment(&group.times, time));
    }

    pub(crate) fn first(&self, pose: &mut [LocalPose]) {
        self.write(pose, |_| Segment::key(0));
    }

    fn write(&self, pose: &mut [LocalPose], at: impl Fn(&Group) -> Segment) {
        for group in &self.groups {
            let at = at(group);
            for (joint, rotation) in group.rotations.sample(at, slerp) {
                pose[joint].rotation = rotation;
            }
            for (joint, translation) in group.translations.sample(at, mix) {
                pose[joint].translation = translation;
            }
            for (joint, scale) in group.scales.sample(at, mix) {
                pose[joint].scale = scale;
            }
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
