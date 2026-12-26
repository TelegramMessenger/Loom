use crate::{Error, Mesh, Vertex};

const SIDE: usize = 33;
const WORDS: usize = 2 * SIDE + 5 * (SIDE * SIDE).div_ceil(2);

impl Mesh {
    pub fn smooth_tile(words: &[u32], start: usize) -> Result<Self, Error> {
        let page = words.get(start..).and_then(|page| page.get(..WORDS)).ok_or(Error::InvalidMesh)?;
        let mut vertices = Vec::with_capacity(SIDE * SIDE);
        let mut indices = Vec::with_capacity((SIDE - 1) * (SIDE - 1) * 6);
        for i in 0..SIDE * SIDE {
            let at = 2 * SIDE + i / 2 * 5;
            let (height, normal, color) = if i % 2 == 0 {
                (page[at], page[at + 1] & 0xff_ffff, (page[at + 1] >> 24) | ((page[at + 2] & 0xffff) << 8))
            } else {
                (
                    (page[at + 2] >> 16) | (page[at + 3] << 16),
                    (page[at + 3] >> 16) | ((page[at + 4] & 255) << 16),
                    page[at + 4] >> 8,
                )
            };
            let position = [page[i % SIDE], height, page[SIDE + i / SIDE]].map(f32::from_bits);
            let normal = std::array::from_fn(|k| ((normal >> (8 * k)) as i8).max(-127) as f32 / 127.);
            vertices.push(Vertex { position, normal, color: color | 0xff00_0000, uv: [0.; 2] });
            if i % SIDE < SIDE - 1 && i / SIDE < SIDE - 1 {
                let a = i as u32;
                let b = a + SIDE as u32;
                indices.extend([a, b, a + 1, a + 1, b, b + 1]);
            }
        }
        Self::new(vertices, indices)
    }

    pub fn block_tile(words: &[u32]) -> Result<Self, Error> {
        const QUADS: usize = 2 * SIDE + 2;
        const NORMALS: [[f32; 3]; 5] = [[0., 1., 0.], [1., 0., 0.], [-1., 0., 0.], [0., 0., 1.], [0., 0., -1.]];
        let palette = *words.get(QUADS - 1).ok_or(Error::InvalidMesh)? as usize;
        let data = words.get(QUADS..palette).ok_or(Error::InvalidMesh)?;
        let quads = data.as_chunks::<2>().0;
        if quads.len() > (SIDE - 1) * (SIDE - 1) * 5 {
            return Err(Error::Limit);
        }
        let shades = words[QUADS - 2];
        let mut vertices = Vec::with_capacity(4 * quads.len());
        let mut indices = Vec::with_capacity(6 * quads.len());
        for &[coords, levels] in quads {
            let face = (coords >> 24) as usize;
            let normal = *NORMALS.get(face).ok_or(Error::InvalidMesh)?;
            let top = palette + 3 * (levels & 2047) as usize;
            let bottom = palette + 3 * ((levels >> 11) & 2047) as usize;
            if top + 2 >= words.len() || bottom >= words.len() {
                return Err(Error::InvalidMesh);
            }
            let color = words[top + if face == 0 { 1 } else { 2 }] & 0xff_ffff;
            let a = vertices.len() as u32;
            for i in 0..4 {
                let far = i >= 2;
                let side = i == 1 || i == 2;
                let right = if face == 0 { far } else { side };
                let x = ((coords >> if right { 12 } else { 0 }) & 63) as usize;
                let z = ((coords >> if side { 18 } else { 6 }) & 63) as usize;
                let position =
                    [words[x.min(SIDE - 1)], words[if far { bottom } else { top }], words[SIDE + z.min(SIDE - 1)]]
                        .map(f32::from_bits);
                let shade = (levels >> (24 + i * 2)) & 3;
                let color = color | ((shades >> (shade * 8)) & 255) << 24;
                vertices.push(Vertex { position, normal, color, uv: [0.; 2] });
            }
            indices.extend([a, a + 1, a + 2, a, a + 2, a + 3]);
        }
        Self::new(vertices, indices)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn smooth_page_pairs_cross_word_boundaries() {
        let mut words = [0; WORDS + 1];
        let page = &mut words[1..];
        page[0] = 1f32.to_bits();
        page[1] = 2f32.to_bits();
        page[SIDE] = 3f32.to_bits();
        page[2 * SIDE..2 * SIDE + 5].copy_from_slice(&[
            7f32.to_bits(),
            0x5600_7f00,
            0x0000_1234,
            0x007f_4080,
            0xff00_0000,
        ]);
        let mesh = Mesh::smooth_tile(&words, 1).expect("smooth");
        let [a, b, ..] = mesh.vertices() else { panic!("pair") };
        assert_eq!((a.position, a.normal, a.color), ([1., 7., 3.], [0., 1., 0.], 0xff12_3456));
        assert_eq!((b.position, b.normal, b.color), ([2., 4., 3.], [1., 0., 0.], 0xffff_0000));
        assert_eq!(mesh.indices().len(), 6144);
        assert!(Mesh::smooth_tile(&words, 2).is_err());
        assert!(Mesh::smooth_tile(&words, usize::MAX).is_err());
    }

    #[test]
    fn a_word_of_padding_before_the_palette_is_not_a_quad() {
        let mut words = [0; 74];
        words[67] = 71;
        words[70] = u32::MAX;
        words[72] = 0x0055_aa33;
        let mesh = Mesh::block_tile(&words).expect("padded block");
        assert_eq!(mesh.vertices().len(), 4);
        assert_eq!(mesh.vertices()[0].color, 0x0055_aa33);
    }

    #[test]
    fn block_palette_is_checked_before_indexing() {
        let mut words = [0; 73];
        words[66] = 0x4433_2211;
        words[67] = 70;
        words[69] = 0xe400_0000;
        words[71] = 0x00bb_aa33;
        let mesh = Mesh::block_tile(&words).expect("block");
        assert_eq!(mesh.vertices()[3].color, 0x44bb_aa33);
        assert!(Mesh::block_tile(&words[..72]).is_err());
        words[68] = 5 << 24;
        assert!(Mesh::block_tile(&words).is_err());
        words[67] = u32::MAX;
        assert!(Mesh::block_tile(&words).is_err());
    }
}
