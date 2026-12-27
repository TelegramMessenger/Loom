use crate::Rect;
use crate::pack::{pack_foreground, pack_rim};
use crate::scene::{Foreground, Scene};

pub fn pack_foreground_aspect(
    f: &Foreground,
    scale: f64,
    width: i64,
    height: i64,
    aspect: Option<f64>,
) -> [f32; 22] {
    let mut v = pack_foreground(f, scale, width, height);
    if let Some(aspect) = aspect.filter(|a| *a > 0.0) {
        v[0] = (scale / (aspect * height as f64)) as f32;
        v[3] = (scale * aspect / width as f64) as f32;
    }
    v
}

pub fn pack_foreground_content(
    f: &Foreground,
    scale: f64,
    width: i64,
    height: i64,
    rect: Rect,
) -> [f32; 22] {
    let mut v = pack_foreground(f, scale, width, height);
    v[18..].copy_from_slice(&crate::rect_ops::glass_box(rect).map(|value| value as f32));
    v
}

impl Scene {
    pub fn rim_values(&self, opacity: f64) -> Option<[f32; 52]> {
        let mut rim = self
            .rim
            .clone()
            .filter(|rim| self.render_options.draw_rim && rim.opacity > 0.0)?;
        rim.opacity *= opacity;
        Some(pack_rim(&rim, 0.0, self.render_options.target_gamma))
    }
}
