use std::hash::{BuildHasher, RandomState};

pub const POINT_COUNT: usize = 6;
pub const CREST_COUNT: usize = 3;
const CREST_SIZE: usize = POINT_COUNT * 4 + 2;
pub const PARAMETER_COUNT: usize = CREST_COUNT * CREST_SIZE + 4;

pub struct WaveRandom {
    state: u64,
}

impl WaveRandom {
    pub fn new(seed: Option<i64>) -> Self {
        let start = seed.map_or_else(
            || RandomState::new().hash_one(0_u8),
            |seed| (seed as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15),
        );
        Self {
            state: if start == 0 {
                0x9e37_79b9_7f4a_7c15
            } else {
                start
            },
        }
    }

    pub fn next_unit(&mut self) -> f64 {
        self.state ^= self.state >> 12;
        self.state ^= self.state << 25;
        self.state ^= self.state >> 27;
        (self.state.wrapping_mul(0x2545_f491_4f6c_dd1d) >> 11) as f64 / 9_007_199_254_740_992.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WaveSpec {
    pub rest: f64,
    pub max_level: f64,
    pub crests: usize,
    pub amplitude: f64,
    pub travel: f64,
    pub flat: bool,
    pub animated: bool,
    pub seed: Option<i64>,
    pub disc: Option<f64>,
}

impl Default for WaveSpec {
    fn default() -> Self {
        Self::from_input(WaveInput::default())
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct WaveInput {
    pub rest: Option<f64>,
    pub max_level: Option<f64>,
    pub crests: Option<f64>,
    pub amplitude: Option<f64>,
    pub travel: Option<f64>,
    pub flat: bool,
    pub animated: Option<bool>,
    pub seed: Option<i64>,
    pub disc: Option<f64>,
}

impl WaveSpec {
    pub const SHADOW_BLUR: f64 = 6.0;
    pub const SHADOW_DROP: f64 = 2.0;
    pub const RIM_WIDTH: f64 = 1.0;
    const SHADOW_MARGIN: f64 = Self::SHADOW_DROP + 3.0 * Self::SHADOW_BLUR + Self::RIM_WIDTH * 0.5;

    pub fn from_input(input: WaveInput) -> Self {
        fn number(value: Option<f64>, fallback: f64, lower: f64, upper: f64) -> f64 {
            value
                .filter(|v| v.is_finite())
                .map_or(fallback, |v| v.clamp(lower, upper))
        }
        Self {
            rest: number(input.rest, 35.0, 1.0, 1024.0),
            max_level: number(input.max_level, 1.5, 0.001, 1_000_000.0),
            crests: number(input.crests, 3.0, 1.0, 3.0) as usize,
            amplitude: number(input.amplitude, 20.0, 0.01, 1024.0),
            travel: number(input.travel, 16.0, 0.0, 1024.0),
            flat: input.flat,
            animated: input.animated.unwrap_or(true),
            seed: input.seed,
            disc: input
                .disc
                .filter(|v| v.is_finite() && *v > 0.0)
                .map(|v| v.min(1024.0)),
        }
    }

    pub fn overflow(&self) -> f64 {
        let active = &MOTIONS[CREST_COUNT.saturating_sub(self.crests)..];
        let randomness = active.iter().map(|m| m.randomness[1]).fold(0.0, f64::max);
        let offset = active.iter().map(|m| m.offset[1]).fold(0.0, f64::max);
        let deepest = self.amplitude * randomness * 0.25 * 1.3 + self.travel * offset;
        (deepest + Self::SHADOW_MARGIN).ceil()
    }

    pub fn height(&self) -> f64 {
        self.disc
            .map_or_else(|| self.rest + self.overflow(), Self::disc_side)
    }

    pub fn edge_inset(&self, width: f64) -> f64 {
        if width > 0.0 {
            (self.rest.min(width) / 2.0 / width).min(0.25)
        } else {
            0.0
        }
    }

    pub fn disc_side(disc: f64) -> f64 {
        let centre_scale = 0.45;
        let root = 1.0 + 5.0_f64.sqrt();
        let far_scale = centre_scale * root * root / 4.0;
        let reach = disc / centre_scale * far_scale * 1.05;
        2.0 * (reach / 2.0 + Self::SHADOW_MARGIN).ceil()
    }
}

#[derive(Clone, Copy)]
struct Motion {
    randomness: [f64; 2],
    speed: [f64; 2],
    offset: [f64; 2],
}

const MOTIONS: [Motion; CREST_COUNT] = [
    Motion {
        randomness: [1.2, 1.7],
        speed: [1.0, 5.8],
        offset: [0.1, 1.0],
    },
    Motion {
        randomness: [1.2, 1.5],
        speed: [1.0, 4.4],
        offset: [0.1, 0.55],
    },
    Motion {
        randomness: [1.0, 1.3],
        speed: [0.9, 3.2],
        offset: [0.0, 0.0],
    },
];

fn interpolate([min, max]: [f64; 2], fraction: f64) -> f64 {
    min + (max - min) * fraction
}

struct Crest {
    motion: Motion,
    from: [[f64; 2]; POINT_COUNT],
    to: [[f64; 2]; POINT_COUNT],
    elapsed: f64,
    duration: f64,
    speed_level: f64,
}

impl Crest {
    fn new(motion: Motion, random: &mut WaveRandom) -> Self {
        let mut crest = Self {
            motion,
            from: [[0.0; 2]; POINT_COUNT],
            to: [[0.0; 2]; POINT_COUNT],
            elapsed: 0.0,
            duration: 1.0,
            speed_level: 0.0,
        };
        crest.from = crest.points(random);
        crest.next(random);
        crest
    }

    fn next(&mut self, random: &mut WaveRandom) {
        self.to = self.points(random);
        let speed = interpolate(self.motion.speed, self.speed_level) * 0.85;
        self.duration = 1.0 / speed.max(0.05);
        self.speed_level = 0.0;
    }

    fn points(&self, random: &mut WaveRandom) -> [[f64; 2]; POINT_COUNT] {
        let randomness = interpolate(self.motion.randomness, self.speed_level);
        let segment = 1.0 / (POINT_COUNT - 1) as f64;
        let range_start = 1.0 / (1.0 + randomness / 10.0);
        let mut points = [[0.0; 2]; POINT_COUNT];
        points[POINT_COUNT - 1] = [1.0, 0.0];
        for (index, point) in points.iter_mut().enumerate().take(POINT_COUNT - 1).skip(1) {
            let offset = (range_start + random.next_unit() * (1.0 - range_start)) / 2.0;
            *point = [
                segment * index as f64 + segment - segment * offset,
                (randomness * random.next_unit() - randomness * 0.5) * offset,
            ];
        }
        points
    }
}

pub struct WaveModel {
    random: WaveRandom,
    crests: [Option<Crest>; CREST_COUNT],
    target: f64,
    level: f64,
}

impl WaveModel {
    pub fn new(crests: usize, seed: Option<i64>) -> Self {
        let mut random = WaveRandom::new(seed);
        let first = CREST_COUNT.saturating_sub(crests);
        let crests =
            std::array::from_fn(|i| (i >= first).then(|| Crest::new(MOTIONS[i], &mut random)));
        Self {
            random,
            crests,
            target: 0.0,
            level: 0.0,
        }
    }

    pub fn target(&self) -> f64 {
        self.target
    }

    pub fn level(&self) -> f64 {
        self.level
    }

    pub fn set_level(&mut self, value: f64) {
        self.target = if value.is_finite() && value > 0.0 {
            value.min(1.0)
        } else {
            0.0
        };
        for crest in self.crests.iter_mut().flatten() {
            crest.speed_level = crest.speed_level.max(self.target);
        }
    }

    pub fn advance(&mut self, seconds: f64) {
        if !seconds.is_finite() {
            return;
        }
        let smoothing = 0.93_f64.powf(seconds * 60.0);
        self.level = self.level * smoothing + self.target * (1.0 - smoothing);
        for crest in self.crests.iter_mut().flatten() {
            crest.elapsed += seconds;
            while crest.elapsed >= crest.duration {
                let remaining = crest.elapsed - crest.duration;
                if remaining == crest.elapsed {
                    break;
                }
                crest.elapsed = remaining;
                crest.from = crest.to;
                crest.next(&mut self.random);
            }
        }
    }

    pub fn ease(x: f64) -> f64 {
        fn curve(t: f64, a: f64, b: f64) -> f64 {
            (((1.0 - 3.0 * b + 3.0 * a) * t + (3.0 * b - 6.0 * a)) * t + 3.0 * a) * t
        }
        fn slope(t: f64, a: f64, b: f64) -> f64 {
            3.0 * (1.0 - 3.0 * b + 3.0 * a) * t * t + 2.0 * (3.0 * b - 6.0 * a) * t + 3.0 * a
        }
        let mut t = x;
        for _ in 0..4 {
            let s = slope(t, 0.42, 0.58);
            if s == 0.0 {
                break;
            }
            t -= (curve(t, 0.42, 0.58) - x) / s;
        }
        let value = curve(t, 0.0, 1.0);
        if value >= 0.997 { 1.0 } else { value }
    }

    pub fn parameters(&self, width: f64, spec: &WaveSpec) -> [f32; PARAMETER_COUNT] {
        let inset = spec.edge_inset(width);
        let last = POINT_COUNT - 1;
        let mut out = [0.0; PARAMETER_COUNT];
        for (data, crest) in out[..CREST_COUNT * CREST_SIZE]
            .as_chunks_mut::<CREST_SIZE>()
            .0
            .iter_mut()
            .zip(&self.crests)
        {
            if let Some(crest) = crest.as_ref().filter(|_| !spec.flat) {
                let motion = crest.motion;
                let lift = if motion.offset[0] > 0.0 {
                    interpolate(motion.offset, self.level) * spec.travel
                } else {
                    0.0
                } / spec.amplitude;
                for (points, segment) in [&crest.from, &crest.to]
                    .into_iter()
                    .zip(data.as_chunks_mut::<{ POINT_COUNT * 2 }>().0)
                {
                    for (i, ([x, y], point)) in points
                        .iter()
                        .copied()
                        .zip(segment.as_chunks_mut::<2>().0.iter_mut())
                        .enumerate()
                    {
                        point[0] = (inset + x * (1.0 - inset * 2.0)) as f32;
                        point[1] = if i == 0 || i == last { y } else { y + lift } as f32;
                    }
                }
                data[CREST_SIZE - 2] =
                    Self::ease((crest.elapsed / crest.duration).clamp(0.0, 1.0)) as f32;
            } else {
                for segment in data.as_chunks_mut::<{ POINT_COUNT * 2 }>().0 {
                    for (i, point) in segment.as_chunks_mut::<2>().0.iter_mut().enumerate() {
                        point[0] = i as f32 / last as f32;
                    }
                }
            }
        }
        out[CREST_COUNT * CREST_SIZE..].copy_from_slice(&[
            width as f32,
            spec.rest as f32,
            spec.amplitude as f32,
            0.5,
        ]);
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn неконечный_шаг_не_меняет_форму_и_следующий_кадр() {
        let spec = WaveSpec::default();
        let mut model = WaveModel::new(3, Some(-41));
        let mut reference = WaveModel::new(3, Some(-41));
        for wave in [&mut model, &mut reference] {
            wave.set_level(1.0);
            wave.advance(0.125);
            wave.set_level(0.0);
        }
        for step in [f64::NAN, f64::NEG_INFINITY, f64::INFINITY] {
            model.advance(step);
            assert_eq!(model.level().to_bits(), reference.level().to_bits());
            assert_eq!(
                model.parameters(0.125, &spec),
                reference.parameters(0.125, &spec)
            );
        }
        model.advance(0.5);
        reference.advance(0.5);
        assert_eq!(model.level().to_bits(), reference.level().to_bits());
        assert_eq!(
            model.parameters(0.125, &spec),
            reference.parameters(0.125, &spec)
        );
    }

    #[test]
    fn волны_совпадают_с_контрольными_кадрами_swift() {
        let mut model = WaveModel::new(3, Some(42));
        let spec = WaveSpec::default();
        let indices = [3, 15, 24, 29, 50, 55, 76];
        let expected = [
            (
                0,
                0,
                [
                    0xbe33_7fe8,
                    0x3d91_dc9d,
                    0x3b63_f2c3,
                    0x3ea1_54d2,
                    0x3b63_f2c3,
                    0x3e63_f1da,
                    0x3b38_4c12,
                ],
            ),
            (
                449,
                0x3fdb_851f_6308_ef8d,
                [
                    0x3e92_916f,
                    0x3ecb_ce6a,
                    0x3e19_6598,
                    0x3d82_9ec5,
                    0x3dbe_6244,
                    0xbe2b_79e9,
                    0x3dee_7b02,
                ],
            ),
            (
                899,
                0x3fd2_7690_c223_77d4,
                [
                    0x3eab_b4d2,
                    0x3ecf_62ab,
                    0x3d40_aed1,
                    0x3ea9_f5d6,
                    0x3f76_03c0,
                    0xbd95_9fee,
                    0x3f7d_ebdb,
                ],
            ),
        ];
        for frame in 0..900 {
            if frame % 37 == 0 {
                model.set_level(f64::from(frame % 111) / 111.0);
            }
            model.advance(if frame % 5 == 0 { 0.05 } else { 1.0 / 120.0 });
            if let Some((_, level, points)) = expected.iter().find(|(index, _, _)| *index == frame)
            {
                let parameters = model.parameters(300.0, &spec);
                assert_eq!(model.level().to_bits(), *level);
                assert_eq!(indices.map(|index| parameters[index].to_bits()), *points);
                assert_eq!(&parameters[78..], &[300.0, 35.0, 20.0, 0.5]);
            }
        }
    }

    #[test]
    fn генератор_повторяет_явное_зерно_и_держит_диапазон() {
        let spec = WaveSpec::default();
        let shape = |seed| WaveModel::new(3, seed).parameters(200.0, &spec);
        assert_eq!(shape(Some(7)), shape(Some(7)));
        assert_ne!(shape(Some(7)), shape(Some(8)));
        assert_ne!(shape(None), shape(None));

        let mut random = WaveRandom::new(Some(0));
        let expected = [
            0x3fab_0767_c534_4290,
            0x3fd5_3113_1e7c_7fa6,
            0x3fe5_08be_6840_0f41,
        ];
        assert_eq!(expected.map(|_| random.next_unit().to_bits()), expected);
        for _ in 0..1000 {
            assert!((0.0..1.0).contains(&random.next_unit()));
        }
    }

    #[test]
    fn спецификация_ограничивает_поля_и_рассчитывает_высоту() {
        let default = WaveSpec::default();
        assert_eq!(default.overflow(), 48.0);
        assert_eq!(default.height(), 83.0);
        assert_eq!(default.edge_inset(20.0), 0.25);
        assert_eq!(default.edge_inset(0.0), 0.0);

        let spec = WaveSpec::from_input(WaveInput {
            rest: Some(40.0),
            max_level: Some(2.0),
            crests: Some(2.9),
            travel: Some(-2.0),
            amplitude: Some(f64::NAN),
            disc: Some(2048.0),
            seed: Some(3),
            ..WaveInput::default()
        });
        assert_eq!(
            [spec.rest, spec.max_level, spec.travel, spec.amplitude],
            [40.0, 2.0, 0.0, 20.0]
        );
        assert_eq!(
            (spec.crests, spec.seed, spec.disc),
            (2, Some(3), Some(1024.0))
        );
        assert_eq!(spec.height(), 2856.0);
        assert!(spec.animated);
    }

    #[test]
    fn плоские_и_отсутствующие_гребни_дают_нулевую_высоту() {
        let flat = WaveSpec::from_input(WaveInput {
            flat: true,
            ..WaveInput::default()
        });
        let shape = WaveModel::new(3, Some(1)).parameters(100.0, &flat);
        let mut model = WaveModel::new(1, Some(1));
        model.set_level(-0.0);
        assert_eq!(model.target().to_bits(), 0);
        model.set_level(f64::INFINITY);
        assert_eq!(model.target(), 0.0);
        model.set_level(1.0);
        model.advance(0.05);
        let one_crest = model.parameters(100.0, &WaveSpec::default());
        assert_eq!(&one_crest[..2 * CREST_SIZE], &shape[..2 * CREST_SIZE]);
        assert_ne!(
            &one_crest[2 * CREST_SIZE..3 * CREST_SIZE],
            &shape[2 * CREST_SIZE..3 * CREST_SIZE]
        );
        assert!(
            shape[..3 * CREST_SIZE]
                .iter()
                .skip(1)
                .step_by(2)
                .all(|coordinate| *coordinate == 0.0)
        );
    }
}
