use crate::{Frame, TableRange, geometry::Affine};

pub const MAX_COMMANDS: usize = 200_000;
pub const MAX_GROUP_DEPTH: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Surface {
    pub width: f32,
    pub height: f32,
    pub scale: f32,
    pub effects: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Revision {
    pub session: u64,
    pub display: u64,
    pub resources: u64,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct BoxShape {
    pub frame: Frame,
    pub radii: [f32; 4],
    pub smooth: bool,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Quad {
    pub shape: BoxShape,
    pub color: u32,
    pub border: f32,
    pub border_color: u32,
    pub gradient: Option<Gradient>,
}

#[derive(Clone, Copy, Debug)]
pub struct Gradient {
    pub angle: f32,
    pub stops: TableRange,
}

#[derive(Clone, Copy, Debug)]
pub struct GradientPicture {
    pub shape: BoxShape,
    pub gradient: Gradient,
    pub center: [f64; 2],
    pub radius: Option<[f64; 2]>,
}

#[derive(Clone, Copy, Debug)]
pub struct ColorStop {
    pub at: f32,
    pub color: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct Shadow {
    pub shape: BoxShape,
    pub offset: [f32; 2],
    pub blur: f32,
    pub spread: f32,
    pub inset: bool,
    pub color: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct TextLine {
    pub block: u32,
    pub line: u32,
    pub x: f32,
    pub baseline: f32,
    pub scale: f32,
    pub opacity: f32,
    pub tint: Option<u32>,
}

#[derive(Clone, Copy, Debug)]
pub struct Picture {
    pub handle: u32,
    pub time: f64,
    pub shape: BoxShape,
    pub image: Frame,
    pub tint: u32,
    pub opacity: f32,
    pub grows: f32,
}

#[derive(Clone, Copy, Debug)]
pub struct Glass {
    pub program: TableRange,
    pub panel: Quad,
}

#[derive(Clone, Copy, Debug)]
pub enum Layer {
    Clip(Frame),
    RoundedClip(BoxShape),
    Opacity(f32),
    Transform(Affine),
    Blur(f32),
}

#[derive(Clone, Copy, Debug)]
pub enum Command {
    Quad(u32),
    Shadow(u32),
    Text(u32),
    Picture(u32),
    Glass(u32),
    GradientPicture(u32),
    Group { layer: u32, children: u32 },
}

#[derive(Clone, Copy, Debug, Default)]
pub struct DisplayList<'a> {
    pub commands: &'a [Command],
    pub quads: &'a [Quad],
    pub shadows: &'a [Shadow],
    pub text: &'a [TextLine],
    pub pictures: &'a [Picture],
    pub glass: &'a [Glass],
    pub gradients: &'a [GradientPicture],
    pub layers: &'a [Layer],
    pub stops: &'a [ColorStop],
    pub programs: &'a [u8],
}

#[derive(Debug, Clone, Copy, Eq, PartialEq)]
pub enum Error {
    Surface,
    Limit,
    Index,
    Group,
    Geometry,
    Effect,
    Resource,
}

impl Surface {
    pub fn validate(self) -> Result<(), Error> {
        let width = (self.width * self.scale).ceil();
        let height = (self.height * self.scale).ceil();
        if self.scale > 0.0
            && self.scale <= 64.0
            && (1.0..=16384.0).contains(&width)
            && (1.0..=16384.0).contains(&height)
            && width * height <= 33_554_432.0
        {
            Ok(())
        } else {
            Err(Error::Surface)
        }
    }
}

fn frame_ok(frame: Frame) -> bool {
    [
        frame.x,
        frame.y,
        frame.width,
        frame.height,
        frame.x + frame.width,
        frame.y + frame.height,
    ]
    .iter()
    .all(|&v| (v as f32).is_finite())
        && frame.width >= 0.0
        && frame.height >= 0.0
}

fn shape_ok(shape: BoxShape) -> bool {
    frame_ok(shape.frame) && shape.radii.iter().all(|r| r.is_finite() && *r >= 0.0)
}

fn opacity_ok(value: f32) -> bool {
    (0.0..=1.0).contains(&value)
}

impl DisplayList<'_> {
    pub fn validate(&self) -> Result<(), Error> {
        if self.commands.len() > MAX_COMMANDS {
            return Err(Error::Limit);
        }
        let mut ends = [0; MAX_GROUP_DEPTH];
        let mut depth = 0;
        let mut stop_work = 0usize;
        for (index, command) in self.commands.iter().enumerate() {
            while depth > 0 && ends[depth - 1] == index {
                depth -= 1;
            }
            let valid = match *command {
                Command::Group { layer, children } => {
                    let end = (index + 1)
                        .checked_add(children as usize)
                        .ok_or(Error::Group)?;
                    let enclosing = depth
                        .checked_sub(1)
                        .map_or(self.commands.len(), |d| ends[d]);
                    if end > enclosing || depth == MAX_GROUP_DEPTH {
                        return Err(Error::Group);
                    }
                    ends[depth] = end;
                    depth += 1;
                    match *self.layers.get(layer as usize).ok_or(Error::Index)? {
                        Layer::Clip(frame) => frame_ok(frame),
                        Layer::RoundedClip(shape) => shape_ok(shape),
                        Layer::Opacity(value) => opacity_ok(value),
                        Layer::Transform(t) => [t.a, t.b, t.c, t.d, t.tx, t.ty]
                            .iter()
                            .all(|&v| (v as f32).is_finite()),
                        Layer::Blur(sigma) => sigma.is_finite() && sigma >= 0.0,
                    }
                }
                Command::Quad(i) => self.quad_ok(
                    *self.quads.get(i as usize).ok_or(Error::Index)?,
                    &mut stop_work,
                )?,
                Command::Shadow(i) => {
                    let s = self.shadows.get(i as usize).ok_or(Error::Index)?;
                    shape_ok(s.shape)
                        && s.offset.iter().all(|v| v.is_finite())
                        && s.blur.is_finite()
                        && s.blur >= 0.0
                        && s.spread.is_finite()
                }
                Command::Text(i) => {
                    let t = self.text.get(i as usize).ok_or(Error::Index)?;
                    t.x.is_finite()
                        && t.baseline.is_finite()
                        && t.scale.is_finite()
                        && t.scale > 0.0
                        && opacity_ok(t.opacity)
                }
                Command::Picture(i) => {
                    let p = self.pictures.get(i as usize).ok_or(Error::Index)?;
                    shape_ok(p.shape)
                        && frame_ok(p.image)
                        && p.time.is_finite()
                        && opacity_ok(p.opacity)
                        && p.grows.is_finite()
                }
                Command::GradientPicture(i) => {
                    let p = self.gradients.get(i as usize).ok_or(Error::Index)?;
                    let quad = Quad {
                        shape: p.shape,
                        gradient: Some(p.gradient),
                        ..Default::default()
                    };
                    self.quad_ok(quad, &mut stop_work)?
                        && p.center.iter().all(|&v| (v as f32).is_finite())
                        && p.radius
                            .is_none_or(|r| r.iter().all(|&v| v > 0. && (v as f32).is_finite()))
                }
                Command::Glass(i) => {
                    let glass = self.glass.get(i as usize).ok_or(Error::Index)?;
                    if glass.program.count > 64 << 20 {
                        return Err(Error::Limit);
                    }
                    glass.program.slice(self.programs).ok_or(Error::Index)?;
                    self.quad_ok(glass.panel, &mut stop_work)?
                }
            };
            if !valid {
                return Err(Error::Geometry);
            }
        }
        Ok(())
    }

    fn quad_ok(&self, quad: Quad, work: &mut usize) -> Result<bool, Error> {
        if let Some(g) = quad.gradient {
            if g.stops.count > 256 {
                return Err(Error::Limit);
            }
            *work += g.stops.count as usize;
            if *work > 1 << 20 {
                return Err(Error::Limit);
            }
            let stops = g.stops.slice(self.stops).ok_or(Error::Index)?;
            if !g.angle.is_finite() || !stops.iter().all(|s| s.at.is_finite()) {
                return Ok(false);
            }
        }
        Ok(shape_ok(quad.shape) && quad.border.is_finite() && quad.border >= 0.0)
    }
}
