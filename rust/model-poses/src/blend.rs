use loom_terrain_particles::rig::LocalPose;
use loom_terrain_particles::rig_math::{
    IDENTITY, Quat, Vec3, dot4, fused, inverse_quat, mul_quat, slerp as arc, unit_quat,
};

#[inline(always)]
pub(crate) fn mix<const N: usize>(a: [f32; N], b: [f32; N], u: f32) -> [f32; N] {
    std::array::from_fn(|i| fused(u, b[i] - a[i], a[i]))
}

#[inline(always)]
pub(crate) fn mix3(a: Vec3, b: Vec3, u: f32) -> Vec3 {
    [
        fused(u, b[0] - a[0], a[0]),
        fused(u, b[1] - a[1], a[1]),
        fused(u, b[2] - a[2], a[2]),
    ]
}

#[inline]
pub fn slerp(a: Quat, b: Quat, u: f32) -> Quat {
    let mut dot = dot4(a, b);
    let mut to = b;
    if dot < 0.0 {
        dot = -dot;
        to = b.map(|v| 0.0 - v);
    }
    let sum = if dot > 0.9995 {
        mix(a, to, u)
    } else {
        let Some((from, to_share)) = shares(dot, u) else {
            return a;
        };
        std::array::from_fn(|i| a[i] * from + to[i] * to_share)
    };
    let length = dot4(sum, sum).sqrt();
    if length > 1e-6 {
        sum.map(|v| v / length)
    } else {
        IDENTITY
    }
}

fn shares(dot: f32, u: f32) -> Option<(f32, f32)> {
    if dot.is_nan() {
        return None;
    }
    let whole = dot.min(1.0).acos();
    let sine = whole.sin();
    if sine.abs() < 1e-6 {
        return None;
    }
    let part = whole * u;
    Some(((whole - part).sin() / sine, part.sin() / sine))
}

#[inline]
pub(crate) fn toward(from: &LocalPose, to: &LocalPose, u: f32) -> LocalPose {
    LocalPose {
        translation: mix(from.translation, to.translation, u),
        rotation: slerp(from.rotation, to.rotation, u),
        scale: mix(from.scale, to.scale, u),
    }
}

#[inline]
pub(crate) fn offset(clip: &LocalPose, first: &LocalPose, w: f32) -> LocalPose {
    let delta = mul_quat(clip.rotation, inverse_quat(first.rotation));
    let turn = arc(IDENTITY, delta, w);
    let ratio: Vec3 = std::array::from_fn(|i| {
        if first.scale[i] != 0.0 {
            clip.scale[i] / first.scale[i]
        } else {
            1.0
        }
    });
    let scale = mix3([1.0, 1.0, 1.0], ratio, w);
    LocalPose {
        translation: std::array::from_fn(|i| (clip.translation[i] - first.translation[i]) * w),
        rotation: turn,
        scale,
    }
}

#[inline]
pub(crate) fn add(pose: &LocalPose, offset: &LocalPose) -> LocalPose {
    LocalPose {
        translation: std::array::from_fn(|i| pose.translation[i] + offset.translation[i]),
        rotation: unit_quat(mul_quat(offset.rotation, pose.rotation)),
        scale: std::array::from_fn(|i| pose.scale[i] * offset.scale[i]),
    }
}
