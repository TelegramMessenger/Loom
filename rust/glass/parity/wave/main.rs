use std::io::{self, Write};

pub use wave::{WaveInput, WaveModel, WaveRandom, WaveSpec};

struct Output(Vec<u8>);

impl Output {
    fn emit(&mut self, value: f64) {
        self.0.extend(value.to_bits().to_le_bytes());
    }

    fn sample(&mut self, model: &WaveModel, spec: &WaveSpec, width: f64) {
        self.emit(model.level());
        self.emit(model.target());
        self.emit(spec.edge_inset(width));
        for value in model.parameters(width, spec) {
            self.0.extend(value.to_bits().to_le_bytes());
        }
    }
}

fn main() -> io::Result<()> {
    let mut output = Output(Vec::new());
    let mut ordinary = WaveModel::new(3, Some(42));
    for frame in 0..900 {
        if frame % 37 == 0 {
            ordinary.set_level(f64::from(frame % 111) / 111.0);
        }
        ordinary.advance(if frame % 5 == 0 { 0.05 } else { 1.0 / 120.0 });
        output.sample(&ordinary, &WaveSpec::default(), 300.0);
    }
    for seed in [0, 1, -1, i64::MIN, i64::MAX] {
        let mut random = WaveRandom::new(Some(seed));
        for _ in 0..1000 {
            output.emit(random.next_unit());
        }
    }
    for level in [
        f64::NEG_INFINITY,
        -1.0,
        -0.0,
        0.0,
        0.5,
        1.0,
        2.0,
        f64::INFINITY,
        f64::NAN,
    ] {
        for crests in 0..=4 {
            for flat in [false, true] {
                let mut model = WaveModel::new(crests, Some(-7));
                let spec = WaveSpec::from_input(WaveInput {
                    rest: Some(-1.0),
                    crests: Some(2.9),
                    amplitude: Some(0.0),
                    travel: Some(-0.0),
                    max_level: Some(f64::INFINITY),
                    disc: Some(2048.0),
                    flat,
                    animated: None,
                    seed: Some(-7),
                });
                for value in [
                    spec.rest,
                    spec.amplitude,
                    spec.travel,
                    spec.max_level,
                    spec.crests as f64,
                    spec.overflow(),
                    spec.height(),
                ] {
                    output.emit(value);
                }
                model.set_level(level);
                for width in [-1.0, -0.0, 0.0, 1.0, 50.0, 1024.0, f64::INFINITY] {
                    model.advance(0.05);
                    output.sample(&model, &spec, width);
                }
            }
        }
    }

    let mut generator = 173_u64;
    let mut next = || {
        generator = generator
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (generator >> 32) as u32
    };
    for scene in 0..96 {
        let seed = i64::from(next()) - i64::from(u32::MAX) / 2;
        let crests = 1 + next() as usize % 3;
        let spec = WaveSpec {
            rest: f64::from(next() % 4097) / 4.0,
            amplitude: f64::from(1 + next() % 4096) / 4.0,
            travel: f64::from(next() % 4097) / 4.0,
            crests,
            flat: scene % 11 == 0,
            disc: (scene % 3 == 0).then(|| f64::from(1 + next() % 1024)),
            ..WaveSpec::default()
        };
        output.emit(spec.overflow());
        output.emit(spec.height());
        let mut model = WaveModel::new(crests, Some(seed));
        for frame in 0..80 {
            model.set_level(f64::from(next() % 1100) / 1024.0);
            let dt = f64::from(next() % 384) / 1024.0;
            model.advance(if frame % 23 == 0 { -dt } else { dt });
            let width = f64::from(next() % 4097) / 4.0;
            output.sample(&model, &spec, width);
            output.emit(WaveModel::ease(f64::from(next() % 1025) / 1024.0));
        }
    }
    let widths = [
        f64::from_bits(1),
        0.125,
        1.0_f64.next_down(),
        1.0_f64.next_up(),
        70.0_f64.next_down(),
        70.0_f64.next_up(),
        f64::from(f32::MAX),
    ];
    let phases = [0.0, 1.0 / 60.0, 0.25, 1.0, 3.0, 20.0, 120.0, 120.0];
    for crests in 1..=3 {
        for (i, peak) in [0.0, 0.5, 1.0_f64.next_down(), 1.0].into_iter().enumerate() {
            let spec = WaveSpec {
                crests,
                rest: if i % 2 == 0 { 0.5 } else { 35.0 },
                amplitude: 0.01,
                travel: 1024.0,
                disc: (i % 2 == 0).then_some(0.125),
                ..WaveSpec::default()
            };
            let mut model = WaveModel::new(crests, Some(-41));
            model.set_level(peak);
            model.advance(0.75);
            model.set_level(-0.0);
            for dt in phases {
                model.advance(dt);
                for width in widths {
                    output.sample(&model, &spec, width);
                }
            }
        }
    }
    io::stdout().lock().write_all(&output.0)
}
