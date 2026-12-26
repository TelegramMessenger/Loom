#![forbid(unsafe_code)]

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    Malformed,
    LimitExceeded,
    Empty,
}

use Error::{Empty, LimitExceeded, Malformed};

#[derive(Clone, Copy, Debug)]
pub struct Limits {
    pub meshes: usize,
    pub materials: usize,
    pub textures: usize,
    pub vertices: usize,
    pub triangles: usize,
    pub texture_dimension: usize,
    pub texture_bytes: usize,
    pub payload_bytes: usize,
}

impl Limits {
    pub const UNTRUSTED: Self = Self {
        meshes: 64,
        materials: 32,
        textures: 4,
        vertices: 25_000,
        triangles: 35_000,
        texture_dimension: 256,
        texture_bytes: 4 << 20,
        payload_bytes: 8 << 20,
    };
    pub const PLUGIN: Self = Self {
        meshes: 256,
        materials: 128,
        textures: 8,
        vertices: 100_000,
        triangles: 150_000,
        texture_dimension: 512,
        texture_bytes: 8 << 20,
        payload_bytes: 16 << 20,
    };
    pub const STANDARD: Self = Self {
        meshes: 4096,
        materials: 1024,
        textures: 32,
        vertices: 1_500_000,
        triangles: 2_000_000,
        texture_dimension: 1024,
        texture_bytes: 48 << 20,
        payload_bytes: 128 << 20,
    };
}

#[derive(Clone, Copy, Debug)]
pub struct Words<'a>(&'a [[u8; 4]]);

impl<'a> Words<'a> {
    pub fn integers(self) -> impl ExactSizeIterator<Item = u32> + 'a {
        self.0.iter().copied().map(u32::from_le_bytes)
    }
    pub fn floats(self) -> impl ExactSizeIterator<Item = f32> + 'a {
        self.integers().map(f32::from_bits)
    }
    fn finite(self) -> bool {
        self.integers().map(|n| n & 0x7fff_ffff).max().unwrap_or(0) < f32::INFINITY.to_bits()
    }
}

#[derive(Debug)]
pub struct Material {
    pub color: [f32; 4],
    pub metalness: f32,
    pub roughness: f32,
    pub texture: i32,
    pub lighting: u32,
    pub double_sided: bool,
}

#[derive(Debug)]
pub struct Texture<'a> {
    pub width: usize,
    pub height: usize,
    pub rgba: &'a [u8],
}

#[derive(Debug)]
pub struct Mesh<'a> {
    pub positions: Words<'a>,
    pub normals: Words<'a>,
    pub texcoords: Words<'a>,
    pub material: i32,
    pub indices: Words<'a>,
}

#[derive(Debug)]
pub struct Model<'a> {
    encoded_size: usize,
    materials: Vec<Material>,
    textures: Vec<Texture<'a>>,
    meshes: Vec<Mesh<'a>>,
}

impl<'a> Model<'a> {
    pub fn encoded(&self) -> Vec<u8> {
        fn word(bytes: &mut Vec<u8>, value: u32) {
            bytes.extend_from_slice(&value.to_le_bytes());
        }
        let mut bytes = Vec::with_capacity(self.encoded_size);
        for value in [
            0x334d4754,
            1,
            self.materials.len() as u32,
            self.textures.len() as u32,
            self.meshes.len() as u32,
        ] {
            word(&mut bytes, value);
        }
        for material in &self.materials {
            for value in material
                .color
                .into_iter()
                .chain([material.metalness, material.roughness])
            {
                word(&mut bytes, value.to_bits());
            }
            word(&mut bytes, material.texture as u32);
            word(&mut bytes, material.lighting);
            word(&mut bytes, u32::from(material.double_sided));
        }
        for texture in &self.textures {
            word(&mut bytes, texture.width as u32);
            word(&mut bytes, texture.height as u32);
            bytes.extend_from_slice(texture.rgba);
        }
        for mesh in &self.meshes {
            word(&mut bytes, (mesh.positions.0.len() / 3) as u32);
            word(&mut bytes, (mesh.indices.0.len() / 3) as u32);
            let flags = u32::from(!mesh.normals.0.is_empty())
                | (u32::from(!mesh.texcoords.0.is_empty()) << 1);
            word(&mut bytes, flags);
            word(&mut bytes, mesh.material as u32);
            for section in [mesh.positions, mesh.normals, mesh.texcoords, mesh.indices] {
                bytes.extend_from_slice(section.0.as_flattened());
            }
        }
        bytes
    }

    pub fn materials(&self) -> &[Material] {
        &self.materials
    }
    pub fn textures(&self) -> &[Texture<'a>] {
        &self.textures
    }
    pub fn meshes(&self) -> &[Mesh<'a>] {
        &self.meshes
    }
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Result<&'a [u8], Error> {
        let (prefix, rest) = self.0.split_at_checked(count).ok_or(Malformed)?;
        self.0 = rest;
        Ok(prefix)
    }
    fn word(&mut self) -> Result<u32, Error> {
        let (word, rest) = self.0.split_first_chunk::<4>().ok_or(Malformed)?;
        self.0 = rest;
        Ok(u32::from_le_bytes(*word))
    }
    fn words(&mut self, count: usize, bytes_per_item: usize) -> Result<Words<'a>, Error> {
        let bytes = self.take(count.checked_mul(bytes_per_item).ok_or(Malformed)?)?;
        Ok(Words(bytes.as_chunks::<4>().0))
    }
    fn check_size(&self, sections: &[(usize, usize)]) -> Result<(), Error> {
        sections
            .iter()
            .try_fold(self.0.len(), |remaining, (count, size)| {
                remaining.checked_sub(count.checked_mul(*size)?)
            })
            .map(|_| ())
            .ok_or(Malformed)
    }
}

fn consume(budget: &mut usize, count: usize) -> Result<(), Error> {
    *budget = budget.checked_sub(count).ok_or(LimitExceeded)?;
    Ok(())
}

fn valid_index(index: i32, count: usize) -> bool {
    index == -1 || usize::try_from(index).is_ok_and(|i| i < count)
}

pub fn decode_v1(input: &[u8], mut limits: Limits) -> Result<Model<'_>, Error> {
    if input.len() > limits.payload_bytes {
        return Err(LimitExceeded);
    }
    let mut reader = Reader(input);
    if reader.word()? != 0x334d4754 || reader.word()? != 1 {
        return Err(Malformed);
    }
    let material_count = reader.word()? as usize;
    let texture_count = reader.word()? as usize;
    let mesh_count = reader.word()? as usize;
    if material_count > limits.materials
        || texture_count > limits.textures
        || mesh_count > limits.meshes
    {
        return Err(LimitExceeded);
    }
    reader.check_size(&[(material_count, 36), (texture_count, 12), (mesh_count, 16)])?;
    if mesh_count == 0 {
        return Err(Empty);
    }
    let mut valid = true;
    let mut materials = Vec::with_capacity(material_count);
    for _ in 0..material_count {
        let mut values = [0.0; 6];
        for value in &mut values {
            *value = f32::from_bits(reader.word()?);
            valid &= (0.0..=1.0).contains(value);
        }
        let texture = reader.word()? as i32;
        let lighting = reader.word()?;
        let flags = reader.word()?;
        if !valid_index(texture, texture_count) || lighting > 4 || flags > 1 {
            return Err(Malformed);
        }
        let [r, g, b, a, metalness, roughness] = values;
        materials.push(Material {
            color: [r, g, b, a],
            metalness,
            roughness,
            texture,
            lighting,
            double_sided: flags != 0,
        });
    }
    let mut textures = Vec::with_capacity(texture_count);
    for _ in 0..texture_count {
        let width = reader.word()? as usize;
        let height = reader.word()? as usize;
        if width == 0 || height == 0 || width.max(height) > limits.texture_dimension {
            return Err(LimitExceeded);
        }
        let size = width
            .checked_mul(height)
            .and_then(|n| n.checked_mul(4))
            .ok_or(LimitExceeded)?;
        consume(&mut limits.texture_bytes, size)?;
        textures.push(Texture {
            width,
            height,
            rgba: reader.take(size)?,
        });
    }
    let mut meshes = Vec::with_capacity(mesh_count);
    for _ in 0..mesh_count {
        let vertices = reader.word()? as usize;
        let triangles = reader.word()? as usize;
        let flags = reader.word()?;
        let material = reader.word()? as i32;
        if vertices == 0 || triangles == 0 || flags > 3 || !valid_index(material, material_count) {
            return Err(Malformed);
        }
        consume(&mut limits.vertices, vertices)?;
        consume(&mut limits.triangles, triangles)?;
        let normal_size = if flags & 1 != 0 { 12 } else { 0 };
        let uv_size = if flags & 2 != 0 { 8 } else { 0 };
        reader.check_size(&[(vertices, 12 + normal_size + uv_size), (triangles, 12)])?;
        let positions = reader.words(vertices, 12)?;
        let normals = reader.words(vertices, normal_size)?;
        let texcoords = reader.words(vertices, uv_size)?;
        let indices = reader.words(triangles, 12)?;
        valid &= positions.finite()
            && normals.finite()
            && texcoords.finite()
            && indices
                .integers()
                .max()
                .is_some_and(|i| (i as usize) < vertices);
        meshes.push(Mesh {
            positions,
            normals,
            texcoords,
            material,
            indices,
        });
    }
    if !reader.0.is_empty() || !valid {
        return Err(Malformed);
    }
    Ok(Model {
        encoded_size: input.len(),
        materials,
        textures,
        meshes,
    })
}
