use crate::terrain_particles::rig::{LoomRigPose, LoomRigQuaternion};
use crate::{LoomBridgeAnswer, find, keep};
use loom_model_poses::{Clip, Mode, Scratch};
use loom_terrain_particles::rig::LocalPose;
use std::cell::RefCell;
use std::sync::Arc;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomJointTrack {
    joint: u32,
    keys: u32,
    channels: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomJointKey {
    time: f32,
    pose: LoomRigPose,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomPoseJoint {
    pose: LoomRigPose,
    rank: i32,
    size: i32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomPoseSample {
    clip: i32,
    root: i32,
    time: f32,
    weight: f32,
    mode: u32,
}

#[repr(C)]
#[derive(Default)]
pub struct LoomPoseInterval {
    from: usize,
    to: usize,
    share: f32,
}

struct Set {
    bind: Vec<LocalPose>,
    ranks: Vec<(i32, i32)>,
    clips: Vec<Arc<Clip>>,
}

pub fn clip(tracks: &[LoomJointTrack], values: &[[u8; 4]]) -> LoomBridgeAnswer {
    keep(
        |_| values.len(),
        || {
            Clip::from_keys(
                tracks
                    .iter()
                    .map(|t| (t.joint, t.keys as usize, t.channels)),
                values,
            )
        },
    )
}

pub fn keys(id: u64, joint: u32, out: &mut [LoomJointKey]) -> bool {
    let (Some(clip), Ok(joint)) = (find::<Clip>(id), u16::try_from(joint)) else {
        return false;
    };
    let mut i = 0;
    clip.track(joint, |time, pose| {
        if let Some(key) = out.get_mut(i) {
            *key = LoomJointKey {
                time,
                pose: pose.into(),
            };
        }
        i += 1;
    }) && i == out.len()
}

pub fn set(joints: &[LoomPoseJoint], ids: &[u64]) -> LoomBridgeAnswer {
    keep(
        |_| joints.len(),
        || {
            if joints.len() > u16::MAX as usize {
                return None;
            }
            let clips = ids
                .iter()
                .map(|&id| find::<Clip>(id).filter(|clip| clip.fits(joints.len())))
                .collect::<Option<_>>()?;
            Some(Set {
                bind: joints.iter().map(|j| j.pose.into()).collect(),
                ranks: joints.iter().map(|j| (j.rank, j.size)).collect(),
                clips,
            })
        },
    )
}

#[derive(Default)]
struct Frame {
    scratch: Scratch,
    additive: Option<(u64, i32, u32, u32)>,
}

thread_local! {
    static SCRATCH: RefCell<Frame> = RefCell::default();
}

pub fn evaluate(
    id: u64,
    samples: &[LoomPoseSample],
    snapshot: &[LoomRigPose],
    out: &mut [LoomRigPose],
) -> bool {
    let (Some(set), Some((base, layers))) = (find::<Set>(id), samples.split_first()) else {
        return false;
    };
    if base.mode != 0 || samples.len() > 7 || out.len() != set.bind.len() {
        return false;
    }
    SCRATCH.with_borrow_mut(|Frame { scratch, additive }| {
        let clip = set.clips.get(base.clip as usize);
        if base.clip != -1 && clip.is_none() {
            return false;
        }
        scratch.sample(&set.bind, clip.map(Arc::as_ref), base.time);
        for layer in layers {
            if layer.mode == 1 && layer.clip == -1 {
                if snapshot.len() != out.len() {
                    return false;
                }
                scratch.fade(snapshot.iter().copied().map(Into::into), layer.weight);
                continue;
            }
            let Some(clip) = set.clips.get(layer.clip as usize) else {
                return false;
            };
            let mode = match layer.mode {
                1 => Mode::From,
                2 => Mode::Mix,
                3 => Mode::Replace,
                4 => Mode::Add,
                _ => return false,
            };
            let range = set
                .ranks
                .get(layer.root as usize)
                .map(|&(rank, size)| rank..rank.saturating_add(size));
            if layer.root != -1 && range.is_none() {
                return false;
            }
            let includes = |i: usize| range.as_ref().is_none_or(|r| r.contains(&set.ranks[i].0));
            if mode == Mode::Add {
                let key = (id, layer.clip, layer.time.to_bits(), layer.weight.to_bits());
                if *additive != Some(key) {
                    scratch.prepare_additive(&set.bind, clip, layer.time, layer.weight);
                    *additive = Some(key);
                }
                scratch.add(clip, includes);
            } else {
                scratch.mix(&set.bind, clip, layer.time, layer.weight, mode, includes);
            }
        }
        for (pose, &local) in out.iter_mut().zip(scratch.local()) {
            *pose = local.into();
        }
        true
    })
}

pub fn interval(times: &[f32], time: f32) -> LoomPoseInterval {
    let (from, to, share) = loom_model_poses::interval(times, time);
    LoomPoseInterval { from, to, share }
}

pub fn slerp(a: LoomRigQuaternion, b: LoomRigQuaternion, weight: f32) -> LoomRigQuaternion {
    loom_model_poses::slerp(a.into(), b.into(), weight).into()
}

#[test]
fn shared_offsets_follow_the_asset_clip_time_and_weight_but_not_the_joint_mask() {
    use crate::{DONE, REFUSED, free};
    let bind = LoomRigPose::from(LocalPose::default());
    let joints = [0, 1].map(|rank| LoomPoseJoint {
        pose: bind,
        rank,
        size: 2 - rank,
    });
    let tracks = [LoomJointTrack {
        joint: 0,
        keys: 2,
        channels: 1,
    }];
    let make = |distance: f32| {
        let words = [0., 1., 0., 0., 0., distance, 0., 0.].map(f32::to_le_bytes);
        assert_eq!(clip(&tracks, &words[..7]).state, REFUSED);
        let c = clip(&tracks, &words);
        assert_eq!(c.state, DONE);
        c.id
    };
    let a = make(4.);
    let b = make(8.);
    let first = set(&joints, &[a, b]);
    let second = set(&joints, &[b, a]);
    assert!(free(a) && free(b));
    let base = LoomPoseSample {
        clip: -1,
        root: -1,
        time: 0.,
        weight: 1.,
        mode: 0,
    };
    let sample = |id, clip, root, time, weight| {
        let mut out = [bind; 2];
        let layer = LoomPoseSample {
            clip,
            root,
            time,
            weight,
            mode: 4,
        };
        assert!(evaluate(id, &[base, layer], &[], &mut out));
        out[0].translation.x
    };
    assert_eq!(sample(first.id, 0, 1, 0.5, 1.), 0.);
    assert_eq!(sample(first.id, 0, 0, 0.5, 1.), 2.);
    assert_eq!(sample(first.id, 0, 0, 0.5, 0.5), 1.);
    assert_eq!(sample(first.id, 0, 0, 1., 0.5), 2.);
    assert_eq!(sample(first.id, 1, 0, 1., 0.5), 4.);
    assert_eq!(sample(second.id, 1, 0, 1., 0.5), 2.);
    assert!(free(first.id) && free(second.id));
}
