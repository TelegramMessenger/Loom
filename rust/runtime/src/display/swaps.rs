use super::Stage;
use crate::{
    hashing::Map,
    identity::InstanceId,
    layout::{page::PageLayout, tree::bit},
    model::TableRange,
};
use loom_motion::Curve;
use std::sync::Arc;

const LIMIT: usize = 4096;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Edge {
    Left,
    Right,
    Top,
    Bottom,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SwapMove {
    Fade,
    Push(Edge),
    MoveIn(Edge),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SwapPose {
    pub offset: [f64; 2],
    pub opacity: f64,
}

impl Edge {
    fn across(self, [width, height]: [f64; 2]) -> f64 {
        if matches!(self, Self::Left | Self::Right) {
            width
        } else {
            height
        }
    }

    fn pose(self, distance: f64, opacity: f64) -> SwapPose {
        SwapPose {
            offset: match self {
                Self::Left => [-distance, 0.],
                Self::Right => [distance, 0.],
                Self::Top => [0., -distance],
                Self::Bottom => [0., distance],
            },
            opacity: opacity.min(1.),
        }
    }
}

impl SwapMove {
    pub fn poses(self, progress: f64, size: [f64; 2]) -> [SwapPose; 2] {
        let left = 1. - progress;
        let still = |opacity| SwapPose {
            offset: [0.; 2],
            opacity,
        };
        match self {
            Self::Fade => [still(left), still(progress)],
            Self::Push(edge) | Self::MoveIn(edge) => {
                let way = edge.across(size);
                let gone = (way * progress).round();
                let leaves = if matches!(self, Self::Push(_)) { -gone } else { 0. };
                [edge.pose(leaves, 2. * left), edge.pose(way - gone, 2. * progress)]
            }
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Transition {
    pub movement: SwapMove,
    pub duration: f64,
    pub eases_out: bool,
}

impl Transition {
    fn new(movement: SwapMove, duration: f64) -> Self {
        Self {
            movement,
            duration,
            eases_out: true,
        }
    }

    fn text(name: &str, old: &str, new: &str, reduced: bool) -> Option<Self> {
        if name.is_empty() || old == new {
            return None;
        }
        Some(match name {
            "pushNumeric" => {
                let (from, to) = (number(old)?, number(new)?);
                if reduced || from == to {
                    return None;
                }
                let edge = if to > from { Edge::Bottom } else { Edge::Top };
                Self::new(SwapMove::Push(edge), 0.2)
            }
            "stream" if reduced => return None,
            "stream" => Self::new(SwapMove::Fade, 0.14),
            "push" | "pushDown" => Self::new(SwapMove::Push(Edge::Bottom), 0.22),
            "pushUp" => Self::new(SwapMove::Push(Edge::Top), 0.22),
            _ => Self::new(SwapMove::Fade, 0.22),
        })
    }

    fn container(name: &str, animation: f64, mirrored: bool) -> Self {
        let seconds = if animation > 0. { animation } else { 0.18 };
        let side = |left: bool| {
            if left != mirrored {
                Edge::Left
            } else {
                Edge::Right
            }
        };
        match name {
            "pushFromLeft" => Self::new(SwapMove::Push(side(true)), seconds),
            "pushFromRight" => Self::new(SwapMove::Push(side(false)), seconds),
            "moveInFromTop" => Self::new(SwapMove::MoveIn(Edge::Bottom), seconds),
            "flipOrFade" => Self::new(SwapMove::Fade, 0.2),
            _ => Self {
                eases_out: name != "fadeWithDefaultTiming",
                ..Self::new(SwapMove::Fade, seconds)
            },
        }
    }

    fn progress(self, elapsed: f64) -> f64 {
        let curve = if self.eases_out { "easeOut" } else { "linear" };
        Curve::named(curve, self.duration, 0.).progress(elapsed)
    }
}

const DIGITS: &[u32] = &[
    0x30, 0x660, 0x6f0, 0x7c0, 0x966, 0x9e6, 0xa66, 0xae6, 0xb66, 0xbe6, 0xc66, 0xce6, 0xd66,
    0xde6, 0xe50, 0xed0, 0xf20, 0x1040, 0x1090, 0x17e0, 0x1810, 0x1946, 0x19d0, 0x1a80, 0x1a90,
    0x1b50, 0x1bb0, 0x1c40, 0x1c50, 0xa620, 0xa8d0, 0xa900, 0xa9d0, 0xa9f0, 0xaa50, 0xabf0, 0xff10,
    0x104a0, 0x10d30, 0x11066, 0x110f0, 0x11136, 0x111d0, 0x112f0, 0x11450, 0x114d0, 0x11650,
    0x116c0, 0x11730, 0x118e0, 0x11950, 0x11c50, 0x11d50, 0x11da0, 0x11f50, 0x16a60, 0x16ac0,
    0x16b50, 0x1d7ce, 0x1d7d8, 0x1d7e2, 0x1d7ec, 0x1d7f6, 0x1e140, 0x1e2f0, 0x1e4f0, 0x1e950,
    0x1fbf0,
];

fn digit(c: char) -> Option<u32> {
    let code = u32::from(c);
    let zero = DIGITS[..DIGITS.partition_point(|&zero| zero <= code)].last()?;
    Some(code - zero).filter(|&value| value < 10)
}

fn is_format(c: char) -> bool {
    matches!(
        u32::from(c),
        0xad | 0x600..=0x605
            | 0x61c
            | 0x6dd
            | 0x70f
            | 0x890..=0x891
            | 0x8e2
            | 0x180e
            | 0x200b..=0x200f
            | 0x202a..=0x202e
            | 0x2060..=0x2064
            | 0x2066..=0x206f
            | 0xfeff
            | 0xfff9..=0xfffb
            | 0x110bd
            | 0x110cd
            | 0x13430..=0x1343f
            | 0x1bca0..=0x1bca3
            | 0x1d173..=0x1d17a
            | 0xe0001
            | 0xe0020..=0xe007f
    )
}

fn number(text: &str) -> Option<f64> {
    let text = text.trim();
    let digits = || text.chars().filter_map(digit);
    digits().next()?;
    let value = digits().fold(0., |value, digit| value * 10. + f64::from(digit));
    let sign = text
        .chars()
        .find(|&c| !is_format(c))
        .is_some_and(|c| matches!(c, '-' | '\u{2212}'));
    Some(if sign { -value } else { value })
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) enum Watched {
    Text { style: Arc<str>, text: Arc<str> },
    Children { style: Arc<str>, animation: f64 },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Motion {
    pub movement: SwapMove,
    pub progress: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Swap {
    pub range: TableRange,
    pub id: u64,
    pub turn: u32,
    pub origin: [f64; 2],
    pub size: [f64; 2],
    pub motion: Option<Motion>,
}

pub(crate) struct Track {
    pub(super) drawn: bool,
    shown: Watched,
    children: Vec<InstanceId>,
    turn: u32,
    active: Option<(Transition, f64)>,
}

impl Track {
    fn update(&mut self, next: &Watched, children: Vec<InstanceId>, mirrored: bool, stage: Stage) {
        if self
            .active
            .is_some_and(|(t, start)| stage.time < start || stage.time >= start + t.duration)
        {
            self.active = None;
        }
        let reduced = stage.reduces_motion;
        let found = match (&self.shown, next) {
            (Watched::Text { text: old, .. }, Watched::Text { style, text }) => {
                if old == text {
                    None
                } else {
                    Transition::text(style, old, text, reduced)
                }
            }
            (Watched::Children { .. }, Watched::Children { style, animation }) => {
                if reduced {
                    self.active = None;
                }
                let leaves = self.children.iter().any(|old| !children.contains(old));
                if leaves {
                    self.active = None;
                }
                (leaves && !reduced && !style.is_empty() && !style.starts_with("flip"))
                    .then(|| Transition::container(style, *animation, mirrored))
            }
            _ => {
                self.active = None;
                None
            }
        };
        if let Some(transition) = found {
            self.active = Some((transition, stage.time));
            self.turn = self.turn.wrapping_add(1);
        }
        self.shown = next.clone();
        self.children = children;
    }
}

#[derive(Default)]
pub(crate) struct Swaps {
    pub(super) table: Vec<Swap>,
    tracks: Map<InstanceId, Track>,
}

impl Swaps {
    pub(super) fn clear(&mut self) {
        self.table.clear();
    }

    pub(super) fn begin(&mut self) {
        self.tracks.retain(|_, track| std::mem::take(&mut track.drawn));
    }

    pub(super) fn open(
        &mut self,
        page: &PageLayout,
        element: u32,
        stage: Stage,
        start: usize,
        origin: [f64; 2],
        size: [f64; 2],
    ) -> Option<(usize, bool)> {
        let watched = page.watched.get(&element)?;
        if self.table.len() >= LIMIT || !stage.time.is_finite() {
            return None;
        }
        let id = page.identity(element);
        let mut children = Vec::new();
        if matches!(watched, Watched::Children { .. }) {
            page.swapped_children(element, &mut children);
        }
        let track = self.tracks.entry(id).or_insert_with(|| Track {
            drawn: true,
            shown: watched.clone(),
            children: children.clone(),
            turn: 0,
            active: None,
        });
        track.drawn = true;
        let mirrored = page.layout.tree.n(element).has(bit::RTL);
        track.update(watched, children, mirrored, stage);
        let motion = track.active.map(|(transition, start)| Motion {
            movement: transition.movement,
            progress: transition.progress(stage.time - start),
        });
        let height = match watched {
            Watched::Text { text, .. } if text.is_empty() => 0.,
            _ => size[1],
        };
        self.table.push(Swap {
            range: TableRange {
                start: start as u32,
                count: 0,
            },
            id: id.0,
            turn: track.turn,
            origin,
            size: [size[0], height],
            motion,
        });
        Some((self.table.len() - 1, motion.is_some()))
    }

    pub(super) fn close(&mut self, index: usize, end: usize) {
        if let Some(swap) = self.table.get_mut(index) {
            swap.range.count = (end as u32).saturating_sub(swap.range.start);
        }
    }
}

impl PageLayout {
    pub(crate) fn watch(&mut self, element: u32, next: Option<Watched>) {
        match next {
            Some(next) => {
                self.watched.insert(element, next);
            }
            None if self.watched.is_empty() => {}
            None => {
                self.watched.remove(&element);
            }
        }
    }

    fn swapped_children(&self, element: u32, into: &mut Vec<InstanceId>) {
        let tree = &self.layout.tree;
        for &child in tree.children(element) {
            if tree.is_lazy(child) {
                continue;
            }
            if tree.n(child).kind.transparent() {
                self.swapped_children(child, into);
            } else {
                into.push(self.identity(child));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(text: &str) -> Watched {
        Watched::Text {
            style: "pushNumeric".into(),
            text: text.into(),
        }
    }

    fn track(shown: Watched) -> Track {
        Track {
            drawn: true,
            shown,
            children: vec![],
            turn: 0,
            active: None,
        }
    }

    #[test]
    fn numbers_push_towards_the_larger_one() {
        let up = Transition::text("pushNumeric", "9", "10", false).unwrap();
        assert_eq!(up.movement, SwapMove::Push(Edge::Bottom));
        let down = Transition::text("pushNumeric", "3", "\u{200e}\u{2212}3", false).unwrap();
        assert_eq!(down.movement, SwapMove::Push(Edge::Top));
        let arabic = Transition::text("pushNumeric", "٩", "١٠ views", false).unwrap();
        assert_eq!(arabic.movement, SwapMove::Push(Edge::Bottom));
        assert_eq!(Transition::text("pushNumeric", "Edit", "3", false), None);
        assert_eq!(Transition::text("pushNumeric", "2", "3", true), None);
        assert_eq!(Transition::text("push", "a", "a", false), None);
        assert_eq!(Transition::text("opacity", "a", "b", true).unwrap().duration, 0.22);
    }

    #[test]
    fn containers_mirror_their_edge_and_keep_their_own_duration() {
        let left = Transition::container("pushFromLeft", 0., false);
        assert_eq!((left.movement, left.duration), (SwapMove::Push(Edge::Left), 0.18));
        let mirrored = Transition::container("pushFromLeft", 0.3, true);
        assert_eq!((mirrored.movement, mirrored.duration), (SwapMove::Push(Edge::Right), 0.3));
        assert!(!Transition::container("fadeWithDefaultTiming", 0., false).eases_out);
    }

    #[test]
    fn poses_move_by_whole_points() {
        let [old, new] = SwapMove::Push(Edge::Bottom).poses(0.25, [40., 21.]);
        assert_eq!((old.offset, old.opacity), ([0., -5.], 1.));
        assert_eq!((new.offset, new.opacity), ([0., 16.], 0.5));
        let [old, new] = SwapMove::MoveIn(Edge::Left).poses(0.75, [40., 21.]);
        assert_eq!((old.offset, old.opacity), ([0., 0.], 0.5));
        assert_eq!((new.offset, new.opacity), ([-10., 0.], 1.));
    }

    #[test]
    fn a_swap_ends_with_its_time_and_starts_again_from_the_next_text() {
        let mut shown = track(text("1"));
        shown.update(&text("2"), vec![], false, Stage::at(0.));
        assert_eq!(shown.turn, 1);
        shown.update(&text("2"), vec![], false, Stage::at(0.19));
        assert!(shown.active.is_some());
        shown.update(&text("2"), vec![], false, Stage::at(0.2));
        assert!(shown.active.is_none());
        shown.update(&text("3"), vec![], false, Stage::at(5.));
        assert!(shown.active.is_some_and(|(_, start)| start == 5.));
        assert_eq!(shown.turn, 2);
    }

    #[test]
    fn only_a_child_that_leaves_swaps_the_children() {
        let children = |ids: &[u64]| ids.iter().map(|&id| InstanceId(id)).collect::<Vec<_>>();
        let style = Watched::Children {
            style: "fade".into(),
            animation: 0.,
        };
        let mut shown = Track {
            children: children(&[1]),
            ..track(style.clone())
        };
        shown.update(&style, children(&[1, 2]), false, Stage::at(0.));
        assert!(shown.active.is_none());
        shown.update(&style, children(&[3]), false, Stage::at(1.));
        assert!(shown.active.is_some());
        let calm = Stage {
            reduces_motion: true,
            ..Stage::at(1.1)
        };
        shown.update(&style, children(&[3]), false, calm);
        assert!(shown.active.is_none());
    }
}
