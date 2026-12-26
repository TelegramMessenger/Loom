use crate::rect_ops;
use crate::{Point, Rect, Size};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SegmentSize {
    ExtraLarge,
    Large,
    Regular,
}

impl SegmentSize {
    pub fn from_name(name: &str) -> Option<Self> {
        match name.to_lowercase().as_str() {
            "xl" | "extralarge" | "x-large" | "unified" => Some(Self::ExtraLarge),
            "l" | "large" | "expanded" => Some(Self::Large),
            "r" | "regular" | "compact" | "unifiedcompact" => Some(Self::Regular),
            _ => None,
        }
    }

    pub fn height(self) -> f64 {
        match self {
            Self::ExtraLarge => 36.0,
            Self::Large => 28.0,
            Self::Regular => 24.0,
        }
    }

    pub fn pill_inset(self) -> f64 {
        if self == Self::ExtraLarge { 4.0 } else { 2.0 }
    }

    pub fn label_padding(self) -> f64 {
        match self {
            Self::ExtraLarge => 7.0,
            Self::Large => 6.0,
            Self::Regular => 5.0,
        }
    }

    pub fn pill_gap(self) -> f64 {
        5.0
    }

    pub fn pill_height(self) -> f64 {
        self.height() - 2.0 * self.pill_inset()
    }

    pub fn lift_outset_x(self) -> f64 {
        match self {
            Self::ExtraLarge => 10.0,
            Self::Large => 8.0,
            Self::Regular => 7.0,
        }
    }

    pub fn lift_outset_y(self) -> f64 {
        (self.pill_height() * 1.5 + 2.0 - self.pill_height()) / 2.0
    }

    pub fn displacement_height(self) -> f64 {
        0.75 * self.height()
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct SegmentedLayout {
    pub size: SegmentSize,
    pub text_widths: Vec<f64>,
    pub advances: Vec<f64>,
    pub pill_frames: Vec<Rect>,
    pub control_size: Size,
}

impl SegmentedLayout {
    pub const FONT_SIZE: f64 = 13.0;

    pub fn new(advances: &[f64], size: SegmentSize) -> Self {
        let text_widths: Vec<f64> = advances
            .iter()
            .map(|a| (a * 2.0).ceil() / 2.0 + 2.0)
            .collect();
        let mut x = size.pill_inset();
        let mut pill_frames = Vec::with_capacity(text_widths.len());
        for w in &text_widths {
            let pw = crate::swift_max(size.pill_height(), w + 2.0 * size.label_padding());
            pill_frames.push(Rect::new(x, size.pill_inset(), pw, size.pill_height()));
            x += pw + size.pill_gap();
        }
        let width = if pill_frames.is_empty() {
            2.0 * size.pill_inset()
        } else {
            x - size.pill_gap() + size.pill_inset()
        };
        Self {
            size,
            text_widths,
            advances: advances.to_vec(),
            pill_frames,
            control_size: Size::new(width, size.height()),
        }
    }

    pub fn count(&self) -> usize {
        self.pill_frames.len()
    }

    pub fn pressed_frame(&self, i: usize, selected: usize) -> Rect {
        let mut r = self.pill_frames[i];
        if i == selected {
            return r;
        }
        let (mut left, mut right) = (rect_ops::min_x(r), rect_ops::max_x(r));
        if self.size != SegmentSize::ExtraLarge {
            if i == 0 {
                left += 1.0;
            } else if selected == 0 {
                left -= 1.0;
            }
            return Rect::new(left, rect_ops::min_y(r), right - left, rect_ops::height(r));
        }
        if i == 0 {
            left -= 1.0;
        } else if selected == 0 {
            left += 1.0;
        }
        if i + 1 == self.count() {
            right += 2.0;
        } else if selected + 1 == self.count() {
            right -= 2.0;
        }
        r.x = left;
        r.width = right - left;
        r
    }

    pub fn lifted(&self, r: Rect) -> Rect {
        rect_ops::inset(r, -self.size.lift_outset_x(), -self.size.lift_outset_y())
    }

    pub fn segment_at(&self, x: f64) -> usize {
        let mut best = 0;
        let mut nearest = f64::INFINITY;
        for (i, f) in self.pill_frames.iter().enumerate() {
            let d = if x < rect_ops::min_x(*f) {
                rect_ops::min_x(*f) - x
            } else if x > rect_ops::max_x(*f) {
                x - rect_ops::max_x(*f)
            } else {
                0.0
            };
            if d < nearest {
                nearest = d;
                best = i;
            }
        }
        best
    }

    pub fn clone_anchor(&self, i: usize) -> Point {
        Point::new(
            rect_ops::mid_x(self.slot_frame(i)),
            self.size.height() / 2.0,
        )
    }

    pub fn slot_frame(&self, i: usize) -> Rect {
        let x0 = if i == 0 {
            0.0
        } else {
            rect_ops::max_x(self.pill_frames[i - 1]) + 2.0
        };
        let x1 = if i + 1 == self.count() {
            self.control_size.width
        } else {
            rect_ops::max_x(self.pill_frames[i]) + 2.0
        };
        Rect::new(
            x0,
            0.0,
            x1 - x0,
            if self.size == SegmentSize::Regular {
                25.0
            } else {
                self.size.height()
            },
        )
    }

    pub fn label_text_box(&self, i: usize) -> Rect {
        let f = self.pill_frames[i];
        let w = self.text_widths[i];
        let x = rect_ops::min_x(f) + ((rect_ops::width(f) - w) / 2.0 * 2.0).round() / 2.0;
        let top = ((self.size.height() - 13.0) / 2.0).ceil();
        Rect::new(x, top, w, 13.0)
    }
}
