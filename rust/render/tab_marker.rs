use super::{Batch, Canvas, Painter, scaled, stage};
use crate::desktop::glass;
use loom_render::{Frame, scene_lens::tab_programs};

impl Painter<'_> {
    pub(super) fn tab_marker(&self, batch: &Batch<'_>, canvas: Canvas, at: usize) -> bool {
        let tabs = &self.scene.tabs;
        let Ok(found) = tabs.binary_search_by_key(&(at as u32), |look| look.command) else {
            return false;
        };
        let Some(zoom) = self
            .lens_zoom(batch, canvas)
            .filter(|_| canvas.alpha > 0.999)
        else {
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
        let place = if zoom == 1. {
            canvas.t
        } else {
            canvas.t.then(scaled(1. / zoom))
        };
        let scale = stage(|s| f64::from(s.scale));
        tab_programs(&tabs[found], place, viewport, scale, zoom).is_some_and(|programs| {
            programs
                .iter()
                .all(|bytes| glass::loom_glass(bytes.as_slice().into()))
        })
    }
}
