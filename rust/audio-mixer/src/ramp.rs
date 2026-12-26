use crate::RAMP_FRAMES;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ramp {
    current: f32,
    target: f32,
    step: f32,
    left: usize,
}

impl Ramp {
    pub fn new(value: f32) -> Self {
        Self {
            current: value,
            target: value,
            step: 0.0,
            left: 0,
        }
    }

    pub fn move_to(&mut self, value: f32) {
        if value == self.target {
            return;
        }
        self.target = value;
        self.left = RAMP_FRAMES;
        self.step = (value - self.current) / RAMP_FRAMES as f32;
    }

    pub fn end(&mut self, frames: usize) {
        self.target = 0.0;
        self.left = frames;
        self.step = -self.current / frames as f32;
    }

    pub fn jump(&mut self, value: f32) {
        *self = Self::new(value);
    }

    #[inline(always)]
    pub fn advance(&mut self) -> f32 {
        if self.left > 0 {
            self.left -= 1;
            self.current = if self.left == 0 {
                self.target
            } else {
                self.current + self.step
            };
        }
        self.current
    }

    pub fn skip(&mut self, frames: usize) {
        for _ in 0..frames.min(self.left) {
            self.advance();
        }
    }

    pub(crate) fn pass(&mut self, current: f32, frames: usize) {
        self.current = current;
        self.left -= frames.min(self.left);
    }

    pub(crate) fn step(&self) -> f32 {
        self.step
    }

    pub(crate) fn target(&self) -> f32 {
        self.target
    }

    pub fn current(&self) -> f32 {
        self.current
    }

    pub fn frames_left(&self) -> usize {
        self.left
    }

    pub fn is_silent(&self) -> bool {
        self.left == 0 && self.current == 0.0
    }

    pub fn is_finite(&self) -> bool {
        self.current.is_finite() && self.target.is_finite() && self.step.is_finite()
    }
}
