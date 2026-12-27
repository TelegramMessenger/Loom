use crate::pyramid::PyramidPlan;
use std::ops::Range;

impl PyramidPlan {
    pub fn blurred_level(&self) -> i64 {
        i64::from(!self.no_base_mip)
    }

    pub fn blurred_size(&self) -> (i64, i64) {
        ((self.dst0[0] >> 1).max(1), (self.dst0[1] >> 1).max(1))
    }

    pub fn downsampled_levels(&self) -> Range<i64> {
        let first = self.blurred_level() + 1;
        first..first.max(self.mips)
    }

    pub fn level_size(&self, level: i64) -> (i64, i64) {
        let side = |k: usize| {
            ((if self.no_base_mip {
                self.dst0[k] / 2
            } else {
                self.dst0[k]
            }) >> level)
                .max(1)
        };
        (side(0), side(1))
    }

    pub fn capture_parameters(&self, root_pixels: [i64; 2], origin_pixels: [i64; 2]) -> [f32; 11] {
        let origin = self.cap_origin_canvas();
        [
            origin[0] as f32,
            origin[1] as f32,
            self.cap_size[0] as f32,
            self.cap_size[1] as f32,
            self.cpx as f32,
            f32::from(u8::from(self.downsample_capture)),
            root_pixels[0] as f32,
            root_pixels[1] as f32,
            f32::from(u8::from(self.y_up)),
            origin_pixels[0] as f32,
            origin_pixels[1] as f32,
        ]
    }

    pub fn copy_values(&self, width: i64, height: i64, edge_mode: i64) -> [i64; 9] {
        let base = self.tex_coord_base();
        [
            base[0],
            base[1],
            self.cap_size[0] - 1,
            self.cap_size[1] - 1,
            width,
            height,
            edge_mode,
            i64::from(self.y_up),
            self.cap_size[1],
        ]
    }

    pub fn downsample_parameters(&self, width: i64, height: i64) -> [f32; 5] {
        [
            width as f32,
            height as f32,
            1.0 / width as f32,
            1.0 / height as f32,
            f32::from(u8::from(self.y_up)),
        ]
    }
}
