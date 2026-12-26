use loom_strings::canonical;
use std::collections::HashSet;

use super::{
    Error, Limits, Mesh, Reader, Words,
    animation::{valid_name, valid_times},
    consume,
};
use Error::{LimitExceeded, Malformed};

#[derive(Debug)]
pub struct Target<'a> {
    pub positions: Words<'a>,
    pub normals: Words<'a>,
}

#[derive(Debug)]
pub struct MorphTrack<'a> {
    pub mesh: u32,
    pub times: Words<'a>,
    pub weights: Words<'a>,
}

#[derive(Debug)]
pub struct MorphClip<'a> {
    pub name: &'a str,
    pub duration: f32,
    pub tracks: Vec<MorphTrack<'a>>,
}

fn valid_weights(weights: Words<'_>) -> bool {
    weights.floats().all(|v| v.abs() <= 1000.0)
}

pub(super) fn targets<'a>(
    reader: &mut Reader<'a>,
    vertices: usize,
    normals: bool,
    valid: &mut bool,
) -> Result<(Vec<Target<'a>>, Words<'a>), Error> {
    let count = reader.word()? as usize;
    if count == 0 {
        return Err(Malformed);
    }
    reader.check_size(&[(count, 8)])?;
    if count > 64 {
        return Err(LimitExceeded);
    }
    let weights = reader.words(count, 4)?;
    *valid &= valid_weights(weights);
    let mut targets = Vec::with_capacity(count);
    for _ in 0..count {
        let flags = reader.word()?;
        if flags > 3 {
            return Err(Malformed);
        }
        let positions = reader.words(vertices, if flags & 1 != 0 { 12 } else { 0 })?;
        let normal_deltas = reader.words(vertices, if flags & 2 != 0 { 12 } else { 0 })?;
        *valid &= (normals || flags & 2 == 0)
            && positions
                .floats()
                .chain(normal_deltas.floats())
                .all(|v| v.abs() <= 1e9);
        targets.push(Target {
            positions,
            normals: normal_deltas,
        });
    }
    Ok((targets, weights))
}

pub(super) fn clips<'a>(
    reader: &mut Reader<'a>,
    meshes: &[Mesh<'a>],
    limits: Limits,
) -> Result<Vec<MorphClip<'a>>, Error> {
    let count = reader.word()? as usize;
    if count > limits.clips {
        return Err(LimitExceeded);
    }
    let mut clips = Vec::new();
    for _ in 0..count {
        let name = reader.name(limits)?;
        let duration = f32::from_bits(reader.word()?);
        let track_count = reader.word()? as usize;
        if track_count > meshes.len() {
            return Err(Malformed);
        }
        let mut tracks = Vec::new();
        for _ in 0..track_count {
            let mesh = reader.word()?;
            let keys = reader.word()? as usize;
            let targets = meshes.get(mesh as usize).ok_or(Malformed)?.targets.len();
            if keys > limits.keys_per_track {
                return Err(LimitExceeded);
            }
            if targets == 0 {
                return Err(Malformed);
            }
            let weight_size = targets.checked_mul(4).ok_or(Malformed)?;
            reader.check_size(&[(keys, 4), (keys, weight_size)])?;
            let times = reader.words(keys, 4)?;
            let weights = reader.words(keys, weight_size)?;
            tracks.push(MorphTrack {
                mesh,
                times,
                weights,
            });
        }
        clips.push(MorphClip {
            name,
            duration,
            tracks,
        });
    }
    Ok(clips)
}

pub(super) fn validate(
    clips: &[MorphClip<'_>],
    meshes: &[Mesh<'_>],
    mut limits: Limits,
) -> Result<(), Error> {
    let mut words_left = limits.payload_bytes / 4;
    for mesh in meshes {
        consume(&mut words_left, mesh.morph_weights.0.len())?;
        for target in &mesh.targets {
            consume(&mut words_left, target.positions.0.len())?;
            consume(&mut words_left, target.normals.0.len())?;
        }
    }
    let mut names = HashSet::new();
    for clip in clips {
        if !valid_name(clip.name)
            || !names.insert(canonical(clip.name))
            || !(0.0..=limits.duration).contains(&clip.duration)
            || clip.tracks.is_empty()
        {
            return Err(Malformed);
        }
        let mut seen = vec![false; meshes.len()];
        for track in &clip.tracks {
            if std::mem::replace(&mut seen[track.mesh as usize], true) || track.times.0.is_empty() {
                return Err(Malformed);
            }
            consume(&mut limits.total_keys, track.times.0.len())?;
            consume(&mut words_left, track.times.0.len())?;
            consume(&mut words_left, track.weights.0.len())?;
            if !valid_times(track.times, clip.duration) || !valid_weights(track.weights) {
                return Err(Malformed);
            }
        }
    }
    Ok(())
}
