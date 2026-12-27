use super::super::exit_groups::Lens;
use super::{Affine, Batch, Canvas, Frame, GlassStyle, Painter, Step, stage};
use crate::desktop::{glass, window};

impl Painter<'_> {
    pub(super) fn lens_zoom(&self, batch: &Batch<'_>, canvas: Canvas) -> Option<f64> {
        let zoom = if (canvas.t.a - 1.).abs() < 1e-6 {
            1.
        } else {
            canvas.t.a
        };
        let is_drawn = batch.effects
            && self.scene.allows_lenses()
            && !canvas.flat
            && canvas.t.straight()
            && (canvas.t.a - canvas.t.d).abs() < 1e-6
            && zoom > 1e-3
            && glass::loom_glass_supported()
            && std::env::var_os("LOOM_GLASS").is_none_or(|value| value != "flat");
        is_drawn.then_some(zoom)
    }

    pub(super) fn lens(
        &self,
        batch: &mut Batch<'_>,
        canvas: Canvas,
        range: std::ops::Range<usize>,
        style: GlassStyle,
    ) -> bool {
        let Some(zoom) = self.lens_zoom(batch, canvas).filter(|_| style.lens) else {
            return false;
        };
        let Some((lens, screen)) = self.single_lens(canvas.t, canvas.alpha, zoom, range, style) else {
            return false;
        };
        let clips = style.clip && lens.path.is_none();
        let Some(bytes) = lens.program(1.) else {
            return false;
        };
        if clips {
            super::host::loom_clip_push(
                screen.x as f32,
                screen.y as f32,
                screen.width as f32,
                screen.height as f32,
            );
        }
        let capture = batch.hosted_depth == 0 && !self.scene.exits.sources.is_empty();
        let start = capture.then(|| stage(|s| s.frame.items.len()));
        let drawn = glass::loom_glass(bytes.as_slice().into());
        if let Some(index) = start
            && drawn
            && stage(|s| s.frame.items.len()) > index
        {
            batch.lenses.push((index, std::rc::Rc::new(lens)));
        }
        if clips {
            super::host::loom_clip_pop();
        }
        drawn
    }

    pub(super) fn single_lens(
        &self,
        t: Affine,
        alpha: f64,
        zoom: f64,
        range: std::ops::Range<usize>,
        style: GlassStyle,
    ) -> Option<(Lens, Frame)> {
        let (size, _) = self.frame.display.surface()?;
        let (bounds, radius, path) = self.scene.commands.get(range.clone())?
            .iter()
            .enumerate()
            .find_map(|(index, command)| match command.step {
                Step::Fill { shell, .. } => Some((shell.frame, shell.radii[0], None)),
                Step::Path { frame, path, .. } => Some((
                    self.anchors.frame(range.start + index, frame),
                    0.,
                    Some(self.scene.paths.get(path as usize)?.text()?),
                )),
                _ => None,
            })?;
        let screen = t.bounds(bounds);
        let unzoomed = if zoom == 1. {
            t
        } else {
            t.then(super::scaled(1. / zoom))
        };
        let frame = unzoomed.bounds(bounds);
        let viewport = Frame {
            width: size.width,
            height: size.height,
            ..Default::default()
        };
        let scale = stage(|s| f64::from(s.scale));
        let tint = if style.clear {
            style.tint
        } else {
            self.scene.glass_tint(style)
        };
        let lens = Lens {
            style,
            tint,
            frame,
            radius,
            viewport,
            scale,
            zoom,
            active: window::loom_host_active(),
            alpha,
            path: path.cloned(),
        };
        Some((lens, screen))
    }
}
