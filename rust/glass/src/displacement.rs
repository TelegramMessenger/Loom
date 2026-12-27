use crate::Rect;
use crate::rect_ops;
use crate::scene::Scene;

#[derive(Clone, Debug)]
pub struct Displacement {
    pub scene: Scene,
    pub lens: Rect,
    pub height: f64,
    pub amount: f32,
    pub flex: f32,
    pub inside: bool,
}

impl Displacement {
    pub fn new(scene: Scene, lens: Rect, height: f64, amount: f32, flex: f32) -> Self {
        Self {
            scene,
            lens,
            height,
            amount,
            flex,
            inside: false,
        }
    }

    pub fn parameters(&self, scale: f64) -> [f32; 8] {
        [
            (rect_ops::min_x(self.lens) * scale) as f32,
            (rect_ops::min_y(self.lens) * scale) as f32,
            (rect_ops::max_x(self.lens) * scale) as f32,
            (rect_ops::max_y(self.lens) * scale) as f32,
            self.height as f32,
            self.amount,
            self.flex,
            if self.inside { 1.0 } else { 0.0 },
        ]
    }
}
