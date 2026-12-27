use super::{Kind, Machine, Programs};
use loom_runtime::{display::SceneShader, session::Session};
use loom_shader_program::Input;
use std::sync::Arc;

#[derive(Default)]
pub struct DocumentFills {
    programs: Programs,
    remaining: usize,
    spent: f64,
}

pub struct FillImage {
    pub width: usize,
    pub height: usize,
    pub pixels: Arc<[u8]>,
}

fn dimensions(size: [f64; 2], scale: f64, cost: f64, work: f64) -> Option<[usize; 2]> {
    let [w, h] = size.map(|n| n * scale);
    if ![w, h, cost].iter().all(|v| v.is_finite() && *v > 0.) || cost > 2e7 {
        return None;
    }
    let fit = (1024. / w.max(h).max(1.))
        .min((work / (cost * (size[0] * size[1] * scale * scale)).max(1.)).sqrt())
        .min(1.);
    let sides = [w, h].map(|n| (n * fit).round().clamp(1., 1024.) as usize);
    ((sides[0].div_ceil(8) * sides[1].div_ceil(2)) as f64 * cost * 16. <= 4e7).then_some(sides)
}

impl DocumentFills {
    pub fn begin(&mut self, session: &Session<'_>) {
        self.programs
            .begin(session.values(), session.document().meta);
        self.spent = 0.;
        self.remaining = 4 * 1024 * 1024;
    }

    pub fn render(
        &mut self,
        session: &Session<'_>,
        shader: &SceneShader,
        size: [f64; 2],
        scale: f64,
    ) -> Option<FillImage> {
        let program = self
            .programs
            .lookup(session.values(), &shader.name, Kind::Fill)?;
        let machine = Machine::<16>::new(&program).ok()?;
        self.draw(machine, shader, size, scale)
    }
    fn draw(
        &mut self,
        mut machine: Machine<16>,
        shader: &SceneShader,
        size: [f64; 2],
        scale: f64,
    ) -> Option<FillImage> {
        let cost = f64::from(machine.cost() as f32 / 16.);
        let work = if shader.moving {
            (2e6 - self.spent).max(2e6 / 32.)
        } else {
            2e7
        };
        let [width, height] = dimensions(size, scale, cost, work)?;
        if shader.moving {
            self.spent += cost * (width * height) as f64;
        }
        self.remaining = self.remaining.checked_sub(width * height)?;
        let size = size.map(|x| x as f32);
        let density = [width as f32 / size[0], height as f32 / size[1]];
        if density.iter().any(|d| !d.is_finite() || *d <= 0.) {
            return None;
        }
        machine.set(Input::Size, &size);
        machine.set(Input::Scale, &[density[0]]);
        machine.set(
            Input::TargetSize,
            &[(size[0] * density[0]).ceil(), (size[1] * density[1]).ceil()],
        );
        machine.set(Input::Time, &[shader.seconds]);
        for (i, &arg) in shader.arguments.iter().enumerate() {
            machine.set_argument(i, arg);
        }
        let mut pixels = Vec::with_capacity(width * height * 4);
        for y in 0..height {
            let py = (y as f32 + 0.5) / density[1];
            for start in (0..width).step_by(16) {
                let count = (width - start).min(16);
                machine.set_lanes(
                    Input::Position,
                    &[
                        std::array::from_fn(|i| ((start + i) as f32 + 0.5) / density[0]),
                        [py; 16],
                    ],
                );
                let lanes = machine.run((1 << count) - 1);
                for i in 0..count {
                    let [r, g, b, a] = lanes.map(|v| (v[i].clamp(0., 1.) * 255. + 0.5) as u8);
                    pixels.extend([r.min(a), g.min(a), b.min(a), a]);
                }
            }
        }
        Some(FillImage {
            width,
            height,
            pixels: pixels.into(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn fills_use_pixel_centers_and_cap_rgb_at_alpha_for_the_last_partial_group() {
        use loom_shader_program::{Expr, Function, Program, Stmt, Type};
        let program = Program {
            kind: Kind::Fill,
            globals: vec![],
            global_values: vec![],
            functions: vec![Function {
                parameters: 0,
                locals: vec![],
                returns: Type::FLOAT4,
                body: vec![Stmt::Result(Some(Expr::Construct(
                    Type::FLOAT4,
                    vec![
                        Expr::Swizzle(Box::new(Expr::Input(Input::Position)), vec![0]),
                        Expr::Float(0.25),
                        Expr::Float(1.),
                        Expr::Float(0.75),
                    ],
                )))],
            }],
        };
        let mut fills = DocumentFills {
            remaining: 1024,
            ..Default::default()
        };
        let shader = SceneShader {
            name: "test".into(),
            arguments: Default::default(),
            seconds: 0.,
            moving: false,
            blurs: Vec::new(),
        };
        let image = fills
            .draw(Machine::new(&program).unwrap(), &shader, [17., 1.], 1.)
            .unwrap();
        assert_eq!(image.pixels.len(), 17 * 4);
        assert_eq!(&image.pixels[..4], &[128, 64, 191, 191]);
        assert_eq!(&image.pixels[64..], &[191, 64, 191, 191]);
    }
    #[test]
    fn document_fill_dimensions_obey_the_side_and_work_limits() {
        assert_eq!(dimensions([336., 212.], 2., 10., 2e7), Some([672, 424]));
        assert_eq!(dimensions([1024., 512.], 2., 1., 2e7), Some([1024, 512]));
        assert_eq!(dimensions([1000., 500.], 1., 160., 2e7), Some([500, 250]));
        assert_eq!(dimensions([1., 1.], 1., 2e7 + 1., 2e7), None);
        assert_eq!(dimensions([f64::INFINITY, 50.], 2., 1., 2e7), None);
        assert_eq!(dimensions([30., 0.], 2., 1., 2e7), None);
    }
}
