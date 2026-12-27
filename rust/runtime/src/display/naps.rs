use super::Scene;
use super::list::{around, framed, joined, widened};
use super::motion::Stage;
use crate::layout::page::PageLayout;
use crate::layout::tree::{NIL, bit};
use crate::model::Frame;

#[derive(Clone, Copy)]
struct Nap {
    element: u32,
    first: u32,
    end: u32,
}

#[derive(Default)]
struct Round {
    movers: Vec<u32>,
    naps: Vec<Nap>,
}

#[derive(Default)]
pub(crate) struct Naps {
    now: Round,
    last: Round,
    key: Option<[u64; 4]>,
    time: f64,
    listens: bool,
    skips: bool,
    pub skipped: usize,
}

pub(super) struct Visit {
    first: usize,
    commands: usize,
    wake: Option<f64>,
}

impl Naps {
    pub fn visit(&mut self, e: u32) {
        if self.listens {
            self.now.movers.push(e);
        }
    }

    pub fn close(&mut self) {
        self.listens = false;
    }
}

impl PageLayout {
    pub(super) fn begin_naps(&mut self, stage: Option<Stage>) {
        let stage = stage.filter(|_| {
            let movers = &self.movers;
            !movers.motions.is_empty() && !movers.lending && movers.updates.is_quiet() && !self.flies()
        });
        let key = stage.map(|stage| {
            [self.stamp()[0], self.theme.generation(), self.pictures as u64, u64::from(stage.reduces_motion)]
        });
        let time = stage.map_or(f64::INFINITY, |stage| stage.time);
        let naps = &mut self.movers.naps;
        std::mem::swap(&mut naps.now, &mut naps.last);
        naps.now.movers.clear();
        naps.now.naps.clear();
        naps.skips = key.is_some() && naps.key == key && naps.time <= time;
        (naps.key, naps.time, naps.listens) = (key, time, key.is_some());
        naps.skipped = 0;
    }

    pub(super) fn spill(&self, e: u32, sides: [f32; 4], mut still: [f32; 4]) -> f32 {
        let node = self.layout.tree.n(e);
        let effects = self.effects.get(&e);
        let transparent = node.kind.transparent();
        let falls = effects.is_some_and(|effects| effects.physics.is_some());
        let strays = self.poses.get(&e).is_some_and(|pose| {
            pose.rotation % 180.0 != 0.0 || self.layout.right_to_left && pose.offset[0] != 0.0
        });
        if falls || strays || self.movers.covers(e) {
            return f32::INFINITY;
        }
        if !transparent {
            still = widened(still, effects.map_or(0.0, |effects| effects.spread()));
            if let Some(pose) = self.posed(e, node.frame) {
                still = joined(still, around(pose.bounds(framed(still))));
            }
        }
        let over = [sides[0] - still[0], sides[1] - still[1], still[2] - sides[2], still[3] - sides[3]];
        let spill = over.into_iter().fold(0.0, f32::max) + 1.0;
        if over.iter().all(|over| over.is_finite()) { spill } else { f32::INFINITY }
    }

    fn is_far(&self, e: u32, clip: Frame, origin: [f64; 2]) -> bool {
        let reach = self.reaches[e as usize];
        if !reach.spill.is_finite() {
            return false;
        }
        let [left, top, right, bottom] = widened(reach.sides, f64::from(reach.spill)).map(f64::from);
        let [x, y] = [clip.x - origin[0], clip.y - origin[1]];
        right < x || bottom < y || left > x + clip.width || top > y + clip.height
    }

    fn naps_on(&mut self, e: u32) -> bool {
        let movers = &mut self.movers;
        let (naps, paint) = (&mut movers.naps, movers.paint);
        let at = self.reaches[e as usize].nap as usize;
        let Some(&nap) = naps.last.naps.get(at).filter(|nap| naps.skips && nap.element == e) else {
            return false;
        };
        let first = naps.now.movers.len();
        for &mover in &naps.last.movers[nap.first as usize..nap.end as usize] {
            if let Some(motion) = movers.motions.get_mut(&mover) {
                movers.painted += usize::from(motion.stamp(paint));
            }
            naps.now.movers.push(mover);
        }
        naps.skipped += 1;
        self.fall_asleep(e, first);
        debug_assert!(self.sleeps_rightly(first), "{e} changed while it was skipped");
        true
    }

    fn fall_asleep(&mut self, e: u32, first: usize) {
        let round = &mut self.movers.naps.now;
        self.reaches[e as usize].nap = round.naps.len() as u32;
        round.naps.push(Nap { element: e, first: first as u32, end: round.movers.len() as u32 });
    }

    fn sleeps_rightly(&self, first: usize) -> bool {
        self.movers.naps.now.movers[first..].iter().all(|&e| {
            let kind = self.layout.tree.n(e).kind;
            let effects = self.effects.get(&e).cloned().unwrap_or_default();
            let frame = self.layer(e, self.layout.tree.n(e).frame);
            let model = self.model(e, kind, &self.paints[e as usize], &effects, frame);
            let motion = self.movers.motions.get(&e);
            motion.is_some_and(|motion| motion.rests_at(&model, &self.traits(e, kind)))
        })
    }

    #[inline(always)]
    pub(super) fn may_nap(&self, e: u32) -> bool {
        const MOVES: u16 = bit::REACHED | bit::ROAMS;
        self.movers.naps.listens && self.layout.tree.n(e).bits & MOVES == MOVES
    }

    pub(super) fn far_visit(&mut self, e: u32, clip: Frame, origin: [f64; 2], into: &mut Scene) -> Option<Option<Visit>> {
        if !self.is_far(e, clip, origin) {
            return None;
        }
        if self.naps_on(e) {
            return Some(None);
        }
        Some(Some(Visit {
            first: self.movers.naps.now.movers.len(),
            commands: into.commands.len(),
            wake: into.wake.take(),
        }))
    }

    pub(super) fn end_visit(&mut self, e: u32, visit: Visit, into: &mut Scene) {
        let rests = into.wake.is_none()
            && into.is_complete()
            && into.commands.len() == visit.commands;
        into.wake = match (into.wake, visit.wake) {
            (Some(a), Some(b)) => Some(a.min(b)),
            (a, b) => a.or(b),
        };
        if rests {
            self.fall_asleep(e, visit.first);
        } else {
            self.reaches[e as usize].nap = NIL;
        }
    }
}

#[cfg(test)]
#[path = "naps_tests.rs"]
mod tests;
