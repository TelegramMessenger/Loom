use std::ops::Range;

#[derive(Clone, Debug)]
pub struct Inputs {
    free: Vec<usize>,
    count: usize,
}

impl Inputs {
    pub fn new(count: usize) -> Self {
        Self {
            free: (0..count).collect(),
            count,
        }
    }

    pub fn is_full(&self) -> bool {
        self.free.is_empty()
    }

    pub fn take_highest(&mut self) -> usize {
        if self.free.is_empty() {
            let count = (self.count * 2).max(1);
            self.free.extend(self.count..count);
            self.count = count;
        }
        self.free.pop().unwrap_or_default()
    }

    pub fn give_back(&mut self, input: usize) {
        self.free.push(input);
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ReadHead {
    frames: usize,
    loops: bool,
    cursor: usize,
}

impl ReadHead {
    pub fn new(frames: usize, rate: u32, loops: bool, offset: f64) -> Self {
        Self::at((offset * f64::from(rate)) as usize, frames, loops)
    }

    pub(crate) fn at(cursor: usize, frames: usize, loops: bool) -> Self {
        Self {
            frames,
            loops,
            cursor: cursor.min(frames),
        }
    }

    pub fn cursor(&self) -> usize {
        self.cursor
    }

    pub fn frames(&self) -> usize {
        self.frames
    }

    pub fn loops(&self) -> bool {
        self.loops
    }

    pub fn take(&mut self, room: usize) -> Option<Range<usize>> {
        if room == 0 || self.frames == 0 {
            return None;
        }
        if self.cursor >= self.frames {
            if !self.loops {
                return None;
            }
            self.cursor = 0;
        }
        let start = self.cursor;
        self.cursor += room.min(self.frames - start);
        Some(start..self.cursor)
    }

    pub fn pass(&mut self, count: usize) {
        if count == 0 {
            return;
        }
        if self.loops && self.frames > 0 {
            self.cursor = (self.cursor + count - 1) % self.frames + 1;
        } else {
            self.cursor = (self.cursor + count).min(self.frames);
        }
    }

    pub fn back(&mut self, count: usize) {
        if count <= self.cursor {
            self.cursor -= count;
        } else if self.frames > 0 {
            self.cursor = (self.frames - (count - self.cursor) % self.frames) % self.frames;
        }
    }
}
