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
    pub cell: [f32; 2],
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
            cell: [6., 10.],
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

    pub fn scalar_cell(size: f32) -> [f32; 2] {
        if size.is_finite() { [size.clamp(4., 32.), (size * 5. / 3.).clamp(6., 48.)] } else { [6., 10.] }
    }

    pub fn normalized(mut self) -> Self {
        fn number(x: f32, fallback: f32, lo: f32, hi: f32) -> f32 {
            if !x.is_finite() {
                fallback
            } else if x <= lo {
                lo
            } else {
                x.min(hi)
            }
        }
        fn range([near, far]: [f32; 2]) -> Option<[f32; 2]> {
            if !near.is_finite() || !far.is_finite() {
                return None;
            }
            let n = number(near, 0., 0., 100000.);
            Some([n, far.clamp(0., 100000.).max(n + 0.01)])
        }
        self.cell = if self.cell.iter().all(|x| x.is_finite()) {
            [self.cell[0].clamp(4., 32.), self.cell[1].clamp(6., 48.)]
        } else {
            [6., 10.]
        };
        self.stars = number(self.stars, 0., 0., 0.25);
        self.palette = &self.palette[..self.palette.len().min(16)];
        self.hue_shift = number(self.hue_shift, 0., 0., 1.);
        self.fog = self.fog.and_then(range);
        self.aerial_range = self.aerial_range.and_then(range);
        self.shade = number(self.shade, 0.12, 0., 1.);
        self.exposure = number(self.exposure, 1., 0.05, 8.);
        self.edge_threshold = number(self.edge_threshold, 0.15, 0.02, 1.);
        self.glow = number(self.glow, 1., 0., 4.);
        self.vignette = number(self.vignette, 0., 0., 1.);
        self.levels = if self.levels < 2 { 0 } else { self.levels.min(64) };
        self.quiet = number(self.quiet, 0., 0., 1.);
        self.outline = number(self.outline, 0., 0., 1.);
        self.focus = number(self.focus, 0.5, 0., 1.);
        self.ground_dim = number(self.ground_dim, 0., 0., 1.);
        self.aerial = number(self.aerial, 0., 0., 1.);
        self
    }
    pub fn animates_without_nodes(&self) -> bool {
        self.animate && self.stars > 0.
    }
}
