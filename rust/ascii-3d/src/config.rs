use crate::Error;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Glyphs {
    pub ramp: u8,
    pub water: u8,
    pub grass: u8,
    pub stars: u8,
}

impl Default for Glyphs {
    fn default() -> Self {
        Self { ramp: 10, water: 6, grass: 6, stars: 3 }
    }
}

impl Glyphs {
    pub fn validate(self) -> Result<(), Error> {
        if !(1..=24).contains(&self.ramp)
            || !(1..=8).contains(&self.water)
            || !(1..=8).contains(&self.grass)
            || !(1..=4).contains(&self.stars)
        {
            return Err(Error::Glyphs);
        }
        Ok(())
    }
    pub fn water_start(self) -> u8 {
        self.ramp.saturating_add(4)
    }
    pub fn grass_start(self) -> u8 {
        self.water_start().saturating_add(self.water)
    }
    pub fn star_start(self) -> u8 {
        self.grass_start().saturating_add(self.grass)
    }
    pub fn quiet_start(self) -> u8 {
        self.star_start().saturating_add(self.stars)
    }
}

#[derive(Clone, Debug)]
pub struct Config<'a> {
    pub edges: bool,
    pub crisp: bool,
    pub levels: u8,
    pub vignette: f32,
    pub stars: f32,
    pub palette: &'a [u32],
    pub hue_shift: f32,
    pub fog: Option<[f32; 2]>,
    pub fog_color: Option<u32>,
    pub background: Option<u32>,
    pub horizon: Option<u32>,
    pub shade: f32,
    pub exposure: f32,
    pub edge_threshold: f32,
    pub glow: f32,
    pub animate: bool,
    pub quiet: f32,
    pub outline: f32,
    pub outline_color: Option<u32>,
    pub focus: f32,
    pub ground_dim: f32,
    pub aerial: f32,
    pub aerial_range: Option<[f32; 2]>,
}

impl Default for Config<'_> {
    fn default() -> Self {
        Self {
            edges: true,
            crisp: false,
            levels: 0,
            vignette: 0.,
            stars: 0.,
            palette: &[],
            hue_shift: 0.,
            fog: None,
            fog_color: None,
            background: None,
            horizon: None,
            shade: 0.12,
            exposure: 1.,
            edge_threshold: 0.15,
            glow: 1.,
            animate: true,
            quiet: 0.,
            outline: 0.,
            outline_color: None,
            focus: 0.5,
            ground_dim: 0.,
            aerial: 0.,
            aerial_range: None,
        }
    }
}

impl Config<'_> {
    pub fn needs_edges(&self) -> bool {
        self.edges || self.outline > 0.
    }
}
