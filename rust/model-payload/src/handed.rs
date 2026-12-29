use crate::{Model, Words};

pub enum Block {
    F32(Vec<f32>),
    U32(Vec<u32>),
    U16(Vec<u16>),
    U8(Vec<u8>),
}

#[derive(Default)]
pub struct Table(pub Vec<u32>);

impl Table {
    pub fn word(&mut self, value: u32) {
        self.0.push(value)
    }

    pub fn count(&mut self, value: usize) {
        self.0.push(value as u32)
    }

    pub fn index(&mut self, value: i32) {
        self.0.push(value as u32)
    }

    pub fn float(&mut self, value: f32) {
        self.0.push(value.to_bits())
    }

    pub fn name(&mut self, text: &str) {
        self.count(text.len());
        self.0.extend(text.bytes().map(u32::from))
    }
}

#[derive(Default)]
struct Handed {
    table: Table,
    blocks: Vec<Block>,
}

impl Handed {
    fn floats(&mut self, words: Words<'_>) {
        let values: Vec<f32> = words.floats().collect();
        self.table.count(values.len());
        if !values.is_empty() {
            self.blocks.push(Block::F32(values))
        }
    }

    fn bytes(&mut self, bytes: &[u8]) {
        self.table.count(bytes.len());
        if !bytes.is_empty() {
            self.blocks.push(Block::U8(bytes.to_vec()))
        }
    }
}

impl Model<'_> {
    pub fn handed(&self) -> (Vec<u32>, Vec<Block>) {
        let mut out = Handed::default();
        for count in [
            self.materials.len(),
            self.textures.len(),
            self.meshes.len(),
            self.joints.len(),
            self.clips.len(),
            self.morph_clips.len(),
        ] {
            out.table.count(count)
        }
        for m in &self.materials {
            for value in m.color {
                out.table.float(value)
            }
            out.table.float(m.metalness);
            out.table.float(m.roughness);
            out.table.index(m.texture);
            out.table.word(m.lighting);
            out.table.word(u32::from(m.double_sided));
            out.table.name(m.name);
            out.table.word(m.surface.coverage);
            out.table.float(m.surface.cutoff);
            out.table.word(m.surface.wrap);
            for value in m.surface.emission {
                out.table.float(value)
            }
            out.table.index(m.surface.emission_texture);
            out.table.word(m.surface.emission_wrap);
            out.table
                .word(m.normal.map_or(u32::MAX, |(texture, _)| texture));
            out.table.float(m.normal.map_or(1.0, |(_, scale)| scale));
            out.table.word(m.finish.unwrap_or(u32::MAX));
        }
        for t in &self.textures {
            out.table.count(t.width);
            out.table.count(t.height);
            out.bytes(t.rgba);
        }
        for m in &self.meshes {
            out.table.index(m.material);
            out.table.name(m.name);
            out.floats(m.positions);
            out.floats(m.normals);
            out.floats(m.texcoords);
            out.table.count(m.joint_indices.len());
            if !m.joint_indices.is_empty() {
                let joints = m.joint_indices.iter().map(|j| u16::from_le_bytes(*j));
                out.blocks.push(Block::U16(joints.collect()))
            }
            out.floats(m.joint_weights);
            out.floats(m.cards);
            out.bytes(m.colors);
            out.table.count(m.targets.len());
            if !m.targets.is_empty() {
                out.floats(m.morph_weights)
            }
            for target in &m.targets {
                out.floats(target.positions);
                out.floats(target.normals);
            }
            let indices: Vec<u32> = m.indices.integers().collect();
            out.table.count(indices.len());
            if !indices.is_empty() {
                out.blocks.push(Block::U32(indices))
            }
        }
        for j in &self.joints {
            out.table.name(j.name);
            out.table.index(j.parent);
            out.table.0.extend(j.transform.integers());
        }
        for clip in &self.clips {
            out.table.name(clip.name);
            out.table.float(clip.duration);
            out.table.count(clip.tracks.len());
            out.table.count(clip.events.len());
            for track in &clip.tracks {
                out.table.word(track.joint);
                out.floats(track.times);
                out.floats(track.translations);
                out.floats(track.rotations);
                out.floats(track.scales);
            }
            for event in &clip.events {
                out.table.float(event.time);
                out.table.name(event.name);
            }
        }
        for clip in &self.morph_clips {
            out.table.name(clip.name);
            out.table.float(clip.duration);
            out.table.count(clip.tracks.len());
            for track in &clip.tracks {
                out.table.word(track.mesh);
                out.floats(track.times);
                out.floats(track.weights);
            }
        }
        (out.table.0, out.blocks)
    }
}
