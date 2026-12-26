use super::{Error, Reader, valid_index};
use Error::Malformed;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Surface {
    pub coverage: u32,
    pub cutoff: f32,
    pub wrap: u32,
    pub emission: [f32; 3],
    pub emission_texture: i32,
    pub emission_wrap: u32,
}

impl Default for Surface {
    fn default() -> Self {
        Self {
            coverage: 0,
            cutoff: 0.0,
            wrap: 0,
            emission: [0.0; 3],
            emission_texture: -1,
            emission_wrap: 0,
        }
    }
}

impl Surface {
    pub(super) fn extended(self) -> bool {
        self != Self::default()
    }

    pub(super) fn read(
        reader: &mut Reader<'_>,
        textures: usize,
        valid: &mut bool,
    ) -> Result<Self, Error> {
        fn wrap(reader: &mut Reader<'_>) -> Result<u32, Error> {
            let code = reader.word()?;
            if code & 3 > 2 || code >> 2 > 2 {
                return Err(Malformed);
            }
            Ok(code)
        }
        let coverage = reader.word()?;
        let cutoff = f32::from_bits(reader.word()?);
        if coverage > 2 || (coverage != 1 && cutoff.to_bits() != 0) {
            return Err(Malformed);
        }
        let wrap_mode = wrap(reader)?;
        let mut emission = [0.0; 3];
        for value in &mut emission {
            *value = f32::from_bits(reader.word()?);
        }
        let emission_texture = reader.word()? as i32;
        let emission_wrap = wrap(reader)?;
        *valid &= valid_index(emission_texture, textures)
            && emission.iter().all(|v| (0.0..=1.0).contains(v))
            && (coverage != 1 || (0.0..=1.0).contains(&cutoff));
        Ok(Self {
            coverage,
            cutoff,
            wrap: wrap_mode,
            emission,
            emission_texture,
            emission_wrap,
        })
    }

    pub(super) fn write(self, bytes: &mut Vec<u8>) {
        for word in [
            self.coverage,
            self.cutoff.to_bits(),
            self.wrap,
            self.emission[0].to_bits(),
            self.emission[1].to_bits(),
            self.emission[2].to_bits(),
            self.emission_texture as u32,
            self.emission_wrap,
        ] {
            bytes.extend_from_slice(&word.to_le_bytes());
        }
    }
}
