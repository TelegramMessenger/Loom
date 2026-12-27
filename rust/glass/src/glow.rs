#[derive(Clone, Copy, Debug)]
pub struct Shadow {
    pub offset: usize,
    pub side: usize,
    pub left: usize,
    pub top: usize,
    pub base_side: f64,
}

impl Shadow {
    pub fn texels(&self) -> &'static [u8] {
        &SHADOW_TEXELS[self.offset..self.offset + self.side * self.side]
    }
}

pub const NOISE_SIDE: usize = 32;

pub static NOISE: &[u8] = include_bytes!("noise.bin");

pub static SHADOW_TEXELS: &[u8] = include_bytes!("shadow_texels.bin");

pub const SHADOWS: [Shadow; 6] = [
    Shadow {
        offset: 0,
        side: 75,
        left: 21,
        top: 53,
        base_side: 54.0,
    },
    Shadow {
        offset: 5625,
        side: 60,
        left: 17,
        top: 42,
        base_side: 42.0,
    },
    Shadow {
        offset: 9225,
        side: 53,
        left: 15,
        top: 37,
        base_side: 36.0,
    },
    Shadow {
        offset: 12034,
        side: 49,
        left: 14,
        top: 34,
        base_side: 66.0,
    },
    Shadow {
        offset: 14435,
        side: 64,
        left: 18,
        top: 45,
        base_side: 90.0,
    },
    Shadow {
        offset: 18531,
        side: 57,
        left: 16,
        top: 40,
        base_side: 160.0,
    },
];
