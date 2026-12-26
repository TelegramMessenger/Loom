use crate::stroke::Segment;
use crate::swift;
use crate::timing::Timing;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Property {
    PositionX,
    PositionY,
    Opacity,
}

impl Property {
    fn index(self) -> usize {
        self as usize
    }

    fn constrained(self, value: f64) -> f64 {
        if self == Self::Opacity { swift::min(1.0, swift::max(0.0, value)) } else { value }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LayerId(pub u32);

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LayerState {
    pub position_x: f64,
    pub position_y: f64,
    pub opacity: f64,
}

impl Default for LayerState {
    fn default() -> Self {
        Self { position_x: 0.0, position_y: 0.0, opacity: 1.0 }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Keyframe {
    pub time: f64,
    pub value: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct Change<'a> {
    pub layer: LayerId,
    pub property: Property,
    pub destination: f64,
    pub timing: Option<Timing>,
    pub keyframes: &'a [Keyframe],
    pub segments: Option<&'a [Segment]>,
    pub token: Option<u64>,
}

impl Change<'_> {
    fn is_valid(&self) -> bool {
        if !self.destination.is_finite() || self.timing.is_some_and(|timing| !timing.is_playable()) {
            return false;
        }
        if self.segments.is_some_and(|segments| segments.len() != self.keyframes.len() + 1) {
            return false;
        }
        let mut last = 0.0;
        for frame in self.keyframes {
            let ok = frame.time > last && frame.time < 1.0 && frame.value.is_finite();
            if !ok {
                return false;
            }
            last = frame.time;
        }
        true
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Update {
    pub layer: LayerId,
    pub property: Property,
    pub value: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Completion {
    pub token: u64,
    pub finished: bool,
}

#[derive(Debug, Default)]
pub struct Output {
    pub updates: Vec<Update>,
    pub completions: Vec<Completion>,
}

impl Output {
    pub fn clear(&mut self) {
        self.updates.clear();
        self.completions.clear();
    }
}

#[derive(Clone, Copy, Debug)]
struct Layer {
    model: [f64; 3],
    presentation: [f64; 3],
    attached: bool,
}

const NONE: u32 = u32::MAX;

#[derive(Clone, Copy, Debug)]
struct Track {
    timing: Timing,
    start: f64,
    end: f64,
    from: f64,
    to: f64,
    token: Option<u64>,
    keys: u32,
    key_count: u32,
    segments: u32,
    hint: u32,
    layer: u32,
    property: Property,
}

impl Track {
    fn slot(&self) -> usize {
        self.layer as usize * 3 + self.property.index()
    }
}

#[derive(Debug, Default)]
pub struct Timeline {
    layers: Vec<Layer>,
    time: f64,
    tracks: Vec<Track>,
    keys: Vec<Keyframe>,
    segments: Vec<Segment>,
    last: Vec<u32>,
    starts: Vec<f64>,
    touched: Vec<u32>,
    valid: Vec<bool>,
}

fn animates(from: f64, to: f64, duration: f64) -> bool {
    duration.is_finite() && duration > 0.0 && from.is_finite() && to.is_finite() && from != to
}

impl Timeline {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn has_animations(&self) -> bool {
        !self.tracks.is_empty()
    }

    pub fn running(&self) -> usize {
        self.tracks.len()
    }

    pub fn make_layer(&mut self, state: LayerState) -> LayerId {
        let sane = |value: f64, fallback: f64| if value.is_finite() { value } else { fallback };
        let opacity = if state.opacity.is_finite() { Property::Opacity.constrained(state.opacity) } else { 1.0 };
        let values = [sane(state.position_x, 0.0), sane(state.position_y, 0.0), opacity];
        self.layers.push(Layer { model: values, presentation: values, attached: true });
        self.last.extend([NONE; 3]);
        self.starts.extend([f64::NAN; 3]);
        LayerId(self.layers.len() as u32 - 1)
    }

    pub fn model(&self, layer: LayerId, property: Property) -> f64 {
        self.layers[layer.0 as usize].model[property.index()]
    }

    pub fn presentation(&self, layer: LayerId, property: Property) -> f64 {
        self.layers[layer.0 as usize].presentation[property.index()]
    }

    pub fn is_attached(&self, layer: LayerId) -> bool {
        self.layers[layer.0 as usize].attached
    }

    pub fn remove(&mut self, layer: LayerId, out: &mut Output) {
        let attached = &mut self.layers[layer.0 as usize].attached;
        if !*attached {
            return;
        }
        *attached = false;
        self.tracks.retain(|track| {
            let gone = track.layer == layer.0;
            if gone && let Some(token) = track.token {
                out.completions.push(Completion { token, finished: false });
            }
            !gone
        });
        self.reclaim();
    }

    pub fn advance(&mut self, timestamp: f64, out: &mut Output) {
        self.commit(timestamp, &[], out);
    }

    pub fn commit(&mut self, timestamp: f64, changes: &[Change], out: &mut Output) {
        if !timestamp.is_finite() {
            out.completions.extend(changes.iter().filter_map(|change| change.token).map(|token| Completion { token, finished: false }));
            return;
        }
        self.time = swift::max(self.time, timestamp);
        let now = self.time;
        self.prepare(changes);
        self.settle(now, changes, out);
        for (index, change) in changes.iter().enumerate() {
            let slot = change.layer.0 as usize * 3 + change.property.index();
            if !(self.layers[change.layer.0 as usize].attached && self.last[slot] == index as u32 && self.valid[index]) {
                finish(change.token, false, out);
                continue;
            }
            let layer = change.layer.0 as usize;
            let from = if self.starts[slot].is_nan() { self.layers[layer].presentation[change.property.index()] } else { self.starts[slot] };
            let to = change.property.constrained(change.destination);
            self.layers[layer].model[change.property.index()] = to;
            match change.timing {
                Some(timing) if timing.duration > 0.0 && (!change.keyframes.is_empty() || animates(from, to, timing.duration)) => {
                    let end = (now + (timing.delay + timing.duration)).next_down().next_down();
                    let keys = self.keys.len() as u32;
                    self.keys.extend_from_slice(change.keyframes);
                    let segments = change.segments.map_or(NONE, |segments| {
                        self.segments.extend_from_slice(segments);
                        (self.segments.len() - segments.len()) as u32
                    });
                    self.tracks.push(Track {
                        timing,
                        start: now,
                        end,
                        from,
                        to,
                        token: change.token,
                        keys,
                        key_count: change.keyframes.len() as u32,
                        segments,
                        hint: 0,
                        layer: change.layer.0,
                        property: change.property,
                    });
                    self.present(layer, change.property, from, out);
                }
                _ => {
                    self.present(layer, change.property, to, out);
                    finish(change.token, true, out);
                }
            }
        }
        for slot in self.touched.drain(..) {
            self.last[slot as usize] = NONE;
            self.starts[slot as usize] = f64::NAN;
        }
        self.reclaim();
    }

    fn prepare(&mut self, changes: &[Change]) {
        self.valid.clear();
        self.valid.extend(changes.iter().map(Change::is_valid));
        for (index, change) in changes.iter().enumerate() {
            let slot = change.layer.0 as usize * 3 + change.property.index();
            if self.last[slot] == NONE {
                self.touched.push(slot as u32);
            }
            self.last[slot] = index as u32;
        }
    }

    fn settle(&mut self, now: f64, changes: &[Change], out: &mut Output) {
        let mut kept = 0;
        for read in 0..self.tracks.len() {
            let track = self.tracks[read];
            let done = now > track.start && now >= track.end;
            let value = if done { track.to } else { self.value(read, now) };
            let slot = track.slot();
            if !changes.is_empty() && self.last[slot] != NONE && self.valid[self.last[slot] as usize] {
                self.starts[slot] = value;
                if let Some(token) = track.token {
                    out.completions.push(Completion { token, finished: done });
                }
                continue;
            }
            self.present(track.layer as usize, track.property, value, out);
            if done {
                finish(track.token, true, out);
            } else {
                self.tracks[kept] = self.tracks[read];
                kept += 1;
            }
        }
        self.tracks.truncate(kept);
    }

    fn present(&mut self, layer: usize, property: Property, value: f64, out: &mut Output) {
        let shown = &mut self.layers[layer].presentation[property.index()];
        if value != *shown {
            *shown = value;
            out.updates.push(Update { layer: LayerId(layer as u32), property, value });
        }
    }

    fn value(&mut self, index: usize, time: f64) -> f64 {
        let track = self.tracks[index];
        let fraction = track.timing.progress(time - track.start);
        let value = if track.key_count == 0 && track.segments == NONE {
            track.from * (1.0 - fraction) + track.to * fraction
        } else {
            self.interpolate(index, fraction)
        };
        if value.is_finite() { track.property.constrained(value) } else { track.from }
    }

    fn interpolate(&mut self, index: usize, fraction: f64) -> f64 {
        let track = self.tracks[index];
        let frames = &self.keys[track.keys as usize..(track.keys + track.key_count) as usize];
        let low = if fraction.is_nan() { searched(frames, fraction) } else { located(frames, fraction, track.hint as usize) };
        self.tracks[index].hint = low as u32;
        let a = if low == 0 { Keyframe { time: 0.0, value: track.from } } else { frames[low - 1] };
        let b = if low == frames.len() { Keyframe { time: 1.0, value: track.to } } else { frames[low] };
        let segment = if track.segments == NONE { Segment::Linear } else { self.segments[track.segments as usize + low] };
        let t = segment.progress(fraction, a.time, b.time);
        a.value * (1.0 - t) + b.value * t
    }

    fn reclaim(&mut self) {
        if self.tracks.is_empty() {
            self.keys.clear();
            self.segments.clear();
        }
    }
}

fn finish(token: Option<u64>, finished: bool, out: &mut Output) {
    if let Some(token) = token {
        out.completions.push(Completion { token, finished });
    }
}

fn located(frames: &[Keyframe], fraction: f64, hint: usize) -> usize {
    let fits = |at: usize| (at == 0 || frames[at - 1].time < fraction) && (at == frames.len() || frames[at].time >= fraction);
    [hint, hint + 1].into_iter().find(|&at| at <= frames.len() && fits(at)).unwrap_or_else(|| frames.partition_point(|frame| frame.time < fraction))
}

fn searched(frames: &[Keyframe], fraction: f64) -> usize {
    let (mut low, mut high) = (0, frames.len());
    while high - low > 8 {
        let mid = low + (high - low) / 2;
        if fraction <= frames[mid].time {
            high = mid;
        } else {
            low = mid + 1;
        }
    }
    while low < high && frames[low].time < fraction {
        low += 1;
    }
    low
}
