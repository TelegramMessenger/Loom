use super::{Batch, Canvas, Frame, GlassStyle, Kind, Painter, Step, stage};
use crate::desktop::{glass, window};
use loom_render::scene_lens::{Coverage, segment_program};

impl Painter<'_> {
    pub(super) fn glass_tabs(
        &self,
        batch: &Batch<'_>,
        canvas: Canvas,
        at: usize,
        style: GlassStyle,
    ) -> bool {
        let Some(command) = self.scene.commands.get(at) else {
            return false;
        };
        let Step::Control {
            kind: Kind::Segments,
            frame,
        } = command.step
        else {
            return false;
        };
        if !style.lens
            || !batch.effects
            || !self.scene.allows_lenses()
            || canvas.flat
            || canvas.alpha <= 0.999
            || !canvas.t.straight()
            || canvas.t.a != 1.
            || canvas.t.d != 1.
            || !glass::loom_glass_supported()
            || std::env::var_os("LOOM_GLASS").is_some_and(|v| v == "flat")
        {
            return false;
        }
        let Some((titles, _)) = self.layout.and_then(|p| p.segment_titles(command.element)) else {
            return false;
        };
        let Some((size, _)) = self.frame.display.surface() else {
            return false;
        };
        let viewport = Frame {
            width: size.width,
            height: size.height,
            ..Default::default()
        };
        let scale = stage(|s| f64::from(s.scale));
        let Some(bytes) = segment_program(
            titles,
            canvas.t.bounds(frame),
            viewport,
            scale,
            style.dark,
            window::loom_host_active(),
            |text, font, point, light, read| {
                let mask = glass::label_mask(
                    text,
                    ".SystemUIFont",
                    font,
                    400.,
                    0,
                    scale as f32,
                    point,
                    light,
                );
                let coverage = if read && mask.width > 0 && mask.height > 0 {
                    let count = (mask.width as usize).checked_mul(mask.height as usize)?;
                    let mut pixels = Vec::new();
                    pixels.try_reserve_exact(count).ok()?;
                    pixels.resize(count, 0);
                    if !glass::loom_label_mask_read(pixels.as_mut_slice().into()) {
                        return None;
                    }
                    Some(Coverage {
                        pixels,
                        bounds: [
                            mask.x,
                            mask.y,
                            mask.width.try_into().ok()?,
                            mask.height.try_into().ok()?,
                        ],
                    })
                } else {
                    None
                };
                Some((mask.advance, coverage))
            },
        ) else {
            return false;
        };
        glass::loom_glass(bytes.as_slice().into())
    }
}
