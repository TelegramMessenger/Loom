use super::{
    Batch, BoxShape, Canvas, DisplayList, Draw, Error, Frame, Outline, Painter, Quad, Step, fill,
    host, list, packed, shape,
};

impl Painter<'_> {
    pub(super) fn baked(
        &mut self,
        batch: &mut Batch<'_>,
        canvas: Canvas,
        range: std::ops::Range<usize>,
        dark: bool,
    ) -> Result<(), Error> {
        let mut panel = None;
        for at in range {
            match self.scene.commands[at].step {
                Step::Fill { shell, color } => {
                    fill(batch, canvas, shape(shell), color)?;
                    panel = Some(shell);
                }
                Step::Border { shell, stroke } => {
                    let line = Quad {
                        shape: shape(shell),
                        border: stroke.width as f32,
                        border_color: packed(stroke.color, canvas.alpha),
                        ..Default::default()
                    };
                    list(
                        batch,
                        canvas,
                        DisplayList {
                            commands: &[Draw::Quad(0)],
                            quads: &[line],
                            ..Default::default()
                        },
                        1.,
                    )?;
                    if let Some(panel) = panel {
                        rim(canvas, shape(panel), dark);
                    }
                }
                step => self.step(batch, at, step, canvas)?,
            }
        }
        Ok(())
    }
}

fn rim(canvas: Canvas, panel: BoxShape, dark: bool) {
    let Frame {
        x,
        y,
        width,
        height,
    } = panel.frame;
    if width <= 1. || height <= 1. || canvas.alpha <= 0. {
        return;
    }
    let radius = f64::from(panel.radii[0]);
    let edge = (radius / height).min(0.5);
    let share = radius / (2. * radius + 1.);
    let (top, bottom) = if dark { (0.22, 0.06) } else { (0.9, 0.35) };
    let bounds = Frame {
        x: x + 0.5,
        y: y + 0.5,
        width: width - 1.,
        height: height - 1.,
    };
    let mut outline = Outline::default();
    loom_render::border::contour(
        &mut outline,
        bounds,
        [(radius - 0.5).max(0.); 4],
        0.5522847498,
    );
    let t = canvas.t;
    host::loom_path_begin();
    host::loom_path_trace(
        outline.verbs.as_slice().into(),
        outline.points.as_slice().into(),
        host::LoomPathPlace {
            a: t.a,
            b: t.b,
            c: t.c,
            d: t.d,
            tx: t.tx,
            ty: t.ty,
        },
    );
    host::loom_gradient(180.);
    for (at, progress) in [(0., 0.), (edge, share), (1. - edge, 1. - share), (1., 1.)] {
        let alpha = top + (bottom - top) * progress;
        host::loom_gradient_stop(at as f32, packed([1., 1., 1., alpha], canvas.alpha));
    }
    host::loom_path_stroke(0, t.magnitude() as f32, 0, 0);
}
