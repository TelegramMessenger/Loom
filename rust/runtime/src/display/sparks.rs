use super::effects::Fields;
use super::scene::Shell;
use super::theme::{Rgba, Theme};
use super::timing::MotionLimits;
use crate::model::{Frame, Value};
use crate::values::Result;
use loom_terrain_particles::rules::{self, Area, CellRates};
use std::f64::consts::{FRAC_PI_2, TAU};

#[derive(Clone, Copy, Debug, PartialEq)]
enum Shape {
    Point,
    Line,
    Rectangle,
    Circle,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Mode {
    Points,
    Outline,
    Surface,
}

#[derive(Debug, PartialEq)]
pub(super) struct Emitter {
    seed: u64,
    shape: Shape,
    mode: Mode,
    placement: [Option<f64>; 4],
    rates: CellRates,
    burst: Option<f64>,
    cap: usize,
    size: f64,
    color: Option<Rgba>,
    velocity: [f64; 2],
    angle: [f64; 2],
    acceleration: [f64; 2],
    scale: [f64; 3],
    alpha: [f64; 2],
    spread: f64,
}

struct Random(u64);
impl Random {
    fn unit(&mut self) -> f64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((z ^ (z >> 31)) >> 11) as f64 / (1u64 << 53) as f64
    }

    fn spread(&mut self) -> f64 {
        self.unit() * 2. - 1.
    }

    fn edge(&mut self) -> f64 {
        if self.unit() < 0.5 { -0.5 } else { 0.5 }
    }
}

impl Emitter {
    pub(super) fn read(
        fields: &Fields<'_>,
        seed: u64,
        theme: &mut Theme,
        limits: &MotionLimits,
    ) -> Result<Option<Self>> {
        if !matches!(fields.record, Value::Record(_))
            || fields.input("style")?.text() == Some("spoiler")
            || !fields.input("image")?.text().unwrap_or_default().is_empty()
            || fields.find("cells")?.is_some()
            || fields.find("colors")?.is_some()
            || fields.input("renderMode")?.text() == Some("additive")
            || fields.input("engine")?.text() == Some("spritekit")
            || fields.find("playing")?.is_some() && !fields.input("playing")?.truthy()
        {
            return Ok(None);
        }
        let n = |key, fallback| fields.length(key).map(|v| v.unwrap_or(fallback));
        let mut rates = CellRates {
            birth_rate: n("birthRate", 10.)?,
            lifetime: n("lifetime", 2.)?,
            lifetime_range: n("lifetimeRange", 0.)?,
        };
        let burst = rules::burst_duration(fields.input("duration")?.finite(), limits.duration);
        let cap = if *limits == MotionLimits::UNTRUSTED {
            300
        } else {
            1500
        };
        rules::configure_cells(
            std::slice::from_mut(&mut rates),
            limits.duration,
            cap as f64,
            None,
            None,
            burst,
            |cell| cell.lifetime + cell.lifetime_range,
        );
        let color = match fields.find("color")? {
            Some(v) => {
                let ink = fields.ink(v, theme)?;
                Some(theme.color(ink, "white"))
            }
            None => None,
        };
        Ok(Some(Self {
            seed,
            shape: match fields.input("shape")?.text() {
                Some("circle" | "sphere") => Shape::Circle,
                Some("rectangle" | "cuboid") => Shape::Rectangle,
                Some("line") => Shape::Line,
                _ => Shape::Point,
            },
            mode: match fields.input("mode")?.text() {
                Some("points") => Mode::Points,
                Some("outline") => Mode::Outline,
                _ => Mode::Surface,
            },
            placement: [
                fields.length("x")?,
                fields.length("y")?,
                fields.length("width")?,
                fields.length("height")?,
            ],
            rates,
            cap,
            burst,
            color,
            size: n("size", 8.)?,
            velocity: [n("velocity", 40.)?, n("velocityRange", 0.)?],
            angle: [
                rules::radians(n("direction", -90.)?),
                rules::radians(n("emissionRange", 0.)?),
            ],
            acceleration: [n("xAcceleration", 0.)?, n("yAcceleration", 0.)?],
            scale: [n("scale", 1.)?, n("scaleRange", 0.)?, n("scaleSpeed", 0.)?],
            alpha: [n("alphaRange", 0.)?, n("alphaSpeed", 0.)?],
            spread: n("colorRange", 0.)?,
        }))
    }

    fn place(&self, area: Area, random: &mut Random) -> [f64; 2] {
        let [x, y] = match (self.shape, self.mode) {
            (Shape::Point, _) => return area.center,
            (Shape::Circle, mode) => {
                let angle = if mode == Mode::Points {
                    (random.unit() * 4.).floor() * FRAC_PI_2
                } else {
                    random.unit() * TAU
                };
                let radius = if mode == Mode::Surface {
                    random.unit().sqrt()
                } else {
                    1.
                };
                return area.circle(angle, radius);
            }
            (Shape::Line, Mode::Points) => [random.edge(), 0.],
            (Shape::Line, _) => [random.unit() - 0.5, 0.],
            (Shape::Rectangle, Mode::Points) => [random.edge(), random.edge()],
            (Shape::Rectangle, Mode::Outline) => {
                let t = random.unit() * 4.;
                let u = t - t.floor() - 0.5;
                match t as u8 {
                    0 => [u, -0.5],
                    1 => [0.5, u],
                    2 => [-u, 0.5],
                    _ => [-0.5, -u],
                }
            }
            (Shape::Rectangle, _) => [random.unit() - 0.5, random.unit() - 0.5],
        };
        [
            area.center[0] + x * area.size[0],
            area.center[1] + y * area.size[1],
        ]
    }

    pub(super) fn emit(
        &self,
        frame: Frame,
        base: Rgba,
        elapsed: f64,
        mut paint: impl FnMut(Shell, Rgba) -> bool,
    ) -> bool {
        let rate = self.rates.birth_rate;
        if rate <= 0. || !elapsed.is_finite() || elapsed < 0. {
            return false;
        }
        let longest = self.rates.lifetime + self.rates.lifetime_range;
        let end = self.burst.map_or(elapsed, |burst| elapsed.min(burst));
        let begin = (elapsed - longest).max(0.);
        if begin > end {
            return false;
        }
        let area = Area::new([frame.width, frame.height], self.placement);
        let low = (begin * rate).ceil() as u64;
        let high = (end * rate).floor() as u64;
        let mut live = 0;
        for number in (low..=high).take(self.cap + 1) {
            if live >= self.cap
                || self
                    .burst
                    .is_some_and(|duration| number as f64 / rate >= duration)
            {
                break;
            }
            let age = elapsed - number as f64 / rate;
            let mut r = Random(self.seed ^ number.wrapping_mul(0xd1b5_4a32_d192_ed03));
            if age < 0.
                || age >= (self.rates.lifetime + self.rates.lifetime_range * r.spread()).max(0.01)
            {
                continue;
            }
            live += 1;
            let speed = self.velocity[0] + self.velocity[1] * r.spread();
            let angle = self.angle[0] + self.angle[1] * r.spread();
            let [x, y] = self.place(area, &mut r);
            r.spread();
            let size =
                self.size * (self.scale[0] + self.scale[1] * r.spread() + self.scale[2] * age);
            if size <= 0. || size > 1e7 {
                continue;
            }
            let mut color = self.color.unwrap_or(base);
            for c in &mut color[..3] {
                *c = (*c + self.spread * r.spread()).clamp(0., 1.);
            }
            color[3] = (color[3] + self.alpha[0] * r.spread() + self.alpha[1] * age).clamp(0., 1.);
            if color[3] <= 0.001 {
                continue;
            }
            let radius = size / 2.;
            let dot = Frame {
                x: frame.x
                    + (x + angle.cos() * speed * age + self.acceleration[0] * age * age / 2.
                        - radius),
                y: frame.y
                    + (y + angle.sin() * speed * age + self.acceleration[1] * age * age / 2.
                        - radius),
                width: size,
                height: size,
            };
            if !paint(
                Shell {
                    frame: dot,
                    radii: [radius; 4],
                    smooth: false,
                },
                color,
            ) {
                return false;
            }
        }
        live != 0 || self.burst.is_none_or(|burst| elapsed < burst)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn emitter() -> Emitter {
        Emitter {
            seed: rules::seed(b"test"),
            shape: Shape::Point,
            mode: Mode::Surface,
            placement: [None; 4],
            rates: CellRates {
                birth_rate: 4.,
                lifetime: 1.,
                lifetime_range: 0.,
            },
            cap: 300,
            burst: Some(0.5),
            size: 8.,
            color: None,
            velocity: [4., 0.],
            angle: [0., 0.],
            acceleration: [0., 8.],
            scale: [1., 0., 0.],
            alpha: [0., -1.],
            spread: 0.,
        }
    }

    #[test]
    fn emission_excludes_the_burst_endpoint_and_retires_at_lifetime() {
        let spark = emitter();
        let frame = Frame {
            x: 5.,
            y: 7.,
            width: 20.,
            height: 40.,
        };
        let mut dots = vec![];
        assert!(spark.emit(frame, [1.; 4], 0.5, |shell, color| {
            dots.push((shell.frame, color[3]));
            true
        }));
        assert_eq!(dots.len(), 2);
        assert_eq!(
            dots[0],
            (
                Frame {
                    x: 13.,
                    y: 24.,
                    width: 8.,
                    height: 8.
                },
                0.5
            )
        );
        assert_eq!(dots[1].1, 0.75);
        assert!(!spark.emit(frame, [1.; 4], 1.25, |_, _| panic!()));
        assert!(!spark.emit(frame, [1.; 4], f64::NAN, |_, _| panic!()));
    }

    #[test]
    fn repeatable_circle_emission_obeys_the_particle_limit() {
        let mut spark = emitter();
        spark.shape = Shape::Circle;
        spark.mode = Mode::Outline;
        spark.cap = 1;
        spark.velocity = [0.; 2];
        spark.acceleration = [0.; 2];
        let frame = Frame {
            x: 0.,
            y: 0.,
            width: 32.,
            height: 32.,
        };
        let mut dots = vec![];
        for _ in 0..2 {
            spark.emit(frame, [1.; 4], 0.25, |shell, _| {
                dots.push(shell.frame);
                true
            });
        }
        assert_eq!(dots.len(), 2);
        assert_eq!(dots[0], dots[1]);
        assert!(((dots[0].x - 12.).hypot(dots[0].y - 12.) - 16.).abs() < 1e-12);
    }
}
