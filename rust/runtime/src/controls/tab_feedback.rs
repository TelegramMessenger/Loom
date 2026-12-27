use super::{
    Point,
    segments::Transition,
    swift_max, swift_min,
    tabs::{Change, State, TabLayout, stretched},
};
use crate::model::Frame;
use loom_motion::Curve;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Stretch {
    pub scale: Point,
    pub translation: Point,
}
impl Default for Stretch {
    fn default() -> Self {
        Self {
            scale: Point { x: 1., y: 1. },
            translation: Point::default(),
        }
    }
}

fn progress(height: f64) -> f64 {
    swift_min(1., swift_max(0., (height - 44.) / 116.))
}
impl Stretch {
    pub fn tracking(size: Point, delta: Point, lift: f64) -> Self {
        let w = swift_max(1., size.x);
        let h = swift_max(1., size.y);
        let aspect = w / h;
        let base = 1. + lift / swift_max(w, h);
        let x = delta.x / aspect;
        let y = delta.y;
        let length = (x * x + y * y).sqrt();
        if length == 0. {
            return Self {
                scale: Point { x: base, y: base },
                ..Self::default()
            };
        }
        let nx = x / length;
        let ny = y / length;
        let k = -1. / ((length / h) / (5. * aspect) + 1.) + 1.;
        let extra = (h + 16. / aspect) / h - 1.;
        let t = extra * k * aspect;
        let a = 1. + t * (nx.abs() - ny.abs()).abs();
        let (x, y) = if nx.abs() > ny.abs() {
            (base * a, base * (1. / a))
        } else {
            (base * (1. / a), base * a)
        };
        Self {
            scale: Point { x, y },
            translation: Point {
                x: nx * 24. * k,
                y: ny * 24. * k,
            },
        }
    }
    pub fn bar(size: Point, start: Point, p: Point) -> Self {
        let w = swift_max(1., size.x);
        let h = swift_max(1., size.y);
        let limit = 6000. + 18000. * progress(swift_min(w, h));
        let lift = 1. + (16. - 12. * progress(h)) / swift_max(w, h);
        let pull = |start: f64, v: f64, side: f64| {
            let inside = (swift_min(side, swift_max(0., v)) - start).abs();
            (inside / 4. + (v - start).abs() - inside) / limit
        };
        let x = pull(start.x, p.x, w);
        let y = pull(start.y, p.y, h);
        Self {
            scale: Point {
                x: lift + x - y,
                y: lift - x + y,
            },
            translation: Point {
                x: if p.x < start.x { -x } else { x } * w,
                y: if p.y < start.y { -y } else { y } * h,
            },
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Spring {
    Lift,
    Drop,
    BarLift,
    BarDrop,
}
impl Spring {
    pub fn parameters(self) -> (f64, f64, f64) {
        match self {
            Self::Lift => (1.36, 568., 39.7),
            Self::Drop => (2., 460., 21.8),
            Self::BarLift => (1., 411., 25.5),
            Self::BarDrop => (1., 311.5, 21.4),
        }
    }
    pub fn curve(self) -> Curve {
        let (mass, stiffness, damping) = self.parameters();
        Curve::stiff(mass, stiffness, damping, 0.)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pill {
    pub frame: Frame,
    pub lifted: bool,
    pub lens: bool,
    pub pill: bool,
    pub plate: bool,
}
impl Pill {
    pub fn dropped(frame: Frame) -> Frame {
        Frame {
            x: frame.x + 10.,
            y: frame.y + 8.,
            width: frame.width - 20.,
            height: frame.height - 16.,
        }
    }
}
pub fn selecting(animated: bool) -> Transition {
    if animated {
        Transition::Spring(0.4)
    } else {
        Transition::Immediate
    }
}
pub fn settling(reduced: bool) -> Transition {
    if reduced {
        Transition::Immediate
    } else {
        Transition::EaseOut(0.22)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refresh {
    Jump,
    Slide,
    Follow(bool),
}

impl State {
    pub fn refresh(
        &self,
        change: Change,
        lens_changed: bool,
        picked: bool,
        moved: impl FnOnce() -> bool,
    ) -> (bool, Refresh) {
        if lens_changed || change.rebuilds {
            return (true, Refresh::Jump);
        }
        let places = self.gesture().is_none() && !picked && moved();
        let refresh = if change.selects && self.gesture().is_none() {
            Refresh::Slide
        } else {
            Refresh::Follow(self.reordering().is_some() || picked)
        };
        (places, refresh)
    }
    pub fn item(
        &self,
        p: Point,
        layout: &TabLayout<'_>,
        mut shown: impl FnMut(usize) -> f64,
    ) -> Option<usize> {
        if self.count() == 0 {
            return None;
        }
        if !self.allows_reordering() {
            return layout.index(p.x);
        }
        let mut best = 0;
        let mut distance = (shown(0) - p.x).abs();
        for i in 1..self.count() {
            let d = (shown(i) - p.x).abs();
            if d < distance {
                distance = d;
                best = i
            }
        }
        Some(best)
    }
    pub fn followed(&self, p: Point) -> Point {
        if self.glass
            && self.stretches()
            && let Some(g) = self.gesture()
        {
            Point {
                x: g.start.x + (p.x - g.start.x).round(),
                y: p.y,
            }
        } else {
            p
        }
    }
    pub fn bar_follows(&self, now: f64) -> bool {
        !self.glass || self.gesture().is_some_and(|g| now >= g.pressed_at + 0.45)
    }
    pub fn bar_stretch(&self, p: Point) -> Option<Stretch> {
        let start = self.gesture()?.start;
        if !self.stretches() {
            return None;
        }
        Some(if self.glass {
            Stretch::bar(self.size(), start, p)
        } else {
            Stretch::tracking(
                self.size(),
                Point {
                    x: p.x - start.x,
                    y: p.y - start.y,
                },
                4.,
            )
        })
    }
    pub fn pill(
        &self,
        layout: &TabLayout<'_>,
        native: bool,
        reduced: bool,
        origin: Point,
        press: Option<Stretch>,
        item: impl FnOnce(usize) -> (Frame, f64),
    ) -> Pill {
        let lifted = self.selecting().is_some() && !reduced;
        let shows = self.reordering().is_none() || reduced;
        let mut frame = if self.reordering().is_some() && self.selected() < layout.item_frames.len()
        {
            let (rest, offset) = item(self.selected());
            layout.over(rest, self.selected(), offset)
        } else {
            let mut f = layout.selection_frame(self.shown(), lifted, native && !self.glass);
            f.x -= origin.x;
            f.y -= origin.y;
            f
        };
        if self.stretches() && lifted {
            if self.glass {
                frame.x += self.selecting().map_or(0., |g| g.overshoot)
            } else if let Some(press) = press {
                frame = stretched(frame, press.scale, press.translation)
            }
        }
        Pill {
            frame,
            lifted,
            lens: native && shows,
            pill: !native && shows,
            plate: !native && lifted,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pose {
    pub offset: f64,
    pub scale: f64,
}
impl Default for Pose {
    fn default() -> Self {
        Self {
            offset: 0.,
            scale: 1.,
        }
    }
}
#[derive(Default)]
pub struct Poses {
    entries: Vec<(u64, Pose, Option<f64>)>,
    pixel_scale: f64,
}
impl Poses {
    fn entry(&mut self, key: u64) -> &mut (u64, Pose, Option<f64>) {
        let i = self
            .entries
            .iter()
            .position(|e| e.0 == key)
            .unwrap_or_else(|| {
                self.entries.push((key, Pose::default(), None));
                self.entries.len() - 1
            });
        &mut self.entries[i]
    }
    pub fn pose(&self, key: u64) -> Pose {
        self.entries
            .iter()
            .find(|e| e.0 == key)
            .map(|e| e.1)
            .unwrap_or_default()
    }
    pub fn set(&mut self, key: u64, offset: Option<f64>, scale: Option<f64>) -> bool {
        let old = self.pose(key);
        let next = Pose {
            offset: offset.unwrap_or(old.offset),
            scale: scale.unwrap_or(old.scale),
        };
        if old == next {
            return false;
        }
        self.entry(key).1 = next;
        true
    }
    pub fn keep(&mut self, keys: &[u64]) {
        self.entries.retain(|e| keys.contains(&e.0))
    }
    pub fn reset(&mut self) {
        for e in &mut self.entries {
            e.1 = Pose::default()
        }
    }
    pub fn place(&mut self, centers: impl IntoIterator<Item = (u64, f64)>, scale: f64) {
        for (key, x) in centers {
            self.entry(key).2 = Some(x)
        }
        self.pixel_scale = scale;
    }
    pub fn placed(&self, centers: impl IntoIterator<Item = (u64, f64)>, scale: f64) -> bool {
        self.pixel_scale == scale
            && centers
                .into_iter()
                .all(|(key, x)| self.entries.iter().any(|e| e.0 == key && e.2 == Some(x)))
    }
}
