use super::{Batch, Canvas, Frame, GlassStyle, Painter, Step, stage};
use crate::desktop::{glass, window};

impl Painter<'_> {
    pub(super) fn lens(
        &self,
        batch: &mut Batch<'_>,
        canvas: Canvas,
        range: std::ops::Range<usize>,
        style: GlassStyle,
    ) -> bool {
        if !style.lens
            || !batch.effects
            || !self.scene.allows_lenses()
            || canvas.flat
            || !canvas.t.straight()
            || canvas.t.a != canvas.t.d
            || !glass::loom_glass_supported()
            || std::env::var_os("LOOM_GLASS").is_some_and(|value| value == "flat")
        {
            return false;
        }
        let Some((size, _)) = self.frame.display.surface() else {
            return false;
        };
        let Some((bounds, radius, path)) = self.scene.commands[range.clone()]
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
            })
        else {
            return false;
        };
        let frame = canvas.t.bounds(bounds);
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
        let lens = super::super::exit_groups::Lens {
            style,
            tint,
            frame,
            radius: radius * canvas.t.magnitude(),
            viewport,
            scale,
            active: window::loom_host_active(),
            alpha: canvas.alpha,
            path: path.cloned(),
        };
        let Some(bytes) = lens.program(1.) else {
            return false;
        };
        if style.clip && path.is_none() {
            super::host::loom_clip_push(
                frame.x as f32,
                frame.y as f32,
                frame.width as f32,
                frame.height as f32,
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
        if style.clip && path.is_none() {
            super::host::loom_clip_pop();
        }
        drawn
    }
}
