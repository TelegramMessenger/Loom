use super::{Departure, FRAME, Grid, InstanceId, Kind, NIL, PageLayout, Size, Stage};
use crate::display::ExitOpacity;
use crate::{
    display::{Command, Step},
    model::Frame,
    page::hosted::HostedExit,
};
use loom_motion::element_transition::Pose;
use std::ops::Range;

const LIMIT: usize = 512;

pub struct Source {
    pub fades: Vec<(Range<usize>, ExitOpacity)>,
    pub id: u64,
    pub start: usize,
    pub end: usize,
    element: u32,
    frame: Frame,
    departure: Departure,
}

#[derive(Clone, Copy)]
pub struct Sample {
    pub time: f64,
    pub id: u64,
    pub frame: Frame,
    pub pose: Pose,
    pub sinks: bool,
}

#[derive(Default)]
pub struct ExitGroups {
    pub sources: Vec<Source>,
    pub samples: Vec<Sample>,
    active: Vec<HostedExit<(u32, Frame, bool)>>,
    screen: Option<(InstanceId, Size, Grid)>,
    time: f64,
}

impl PageLayout {
    pub(crate) fn has_exit_styles(&self) -> bool {
        !self.entrances.styles.is_empty()
    }

    fn exit_fade(&self, commands: &[Command], time: f64) -> Option<ExitOpacity> {
        let leaf = commands.last()?;
        if !matches!(leaf.step, Step::Fill { .. } | Step::Content(_))
            || commands
                .iter()
                .take(commands.len() - 1)
                .any(|c| !matches!(c.step, Step::Group { .. }))
            || self
                .effects
                .get(&leaf.element)?
                .motions
                .as_ref()?
                .scrub
                .is_some()
        {
            return None;
        }
        let track = self.movers.opacity_track(leaf.element)?;
        ExitOpacity::capture(track, time)
    }

    fn exit_owner(&self, mut e: u32) -> Option<u32> {
        while e != NIL {
            if self.entrances.styles.contains_key(&e) {
                return Some(e);
            }
            e = self.layout.tree.n(e).parent;
        }
        None
    }

    fn present(&self, element: u32, id: u64) -> bool {
        self.instance(element)
            .and_then(|n| self.element(n as usize))
            == Some(element)
            && self.identity(element).0 == id
    }
}

impl ExitGroups {
    pub(crate) fn holds_items(&self) -> bool {
        !self.sources.is_empty() || !self.active.is_empty()
    }

    pub(crate) fn update(
        &mut self,
        page: &PageLayout,
        stage: Option<Stage>,
        size: Size,
        grid: Grid,
        commands: &[Command],
        wake: &mut Option<f64>,
    ) {
        self.samples.clear();
        let Some(stage) =
            stage.filter(|s| s.time.is_finite() && !s.reduces_motion && page.root() != NIL)
        else {
            self.sources.clear();
            self.active.clear();
            self.screen = None;
            return;
        };
        let now = stage.time;
        let screen = Some((page.identity(page.root()), size, grid));
        if self.screen != screen || now < self.time {
            self.active.clear();
            self.sources.clear();
        }
        self.time = now;
        self.screen = screen;
        for source in self.sources.drain(..) {
            if self.active.len() >= LIMIT
                || page.present(source.element, source.id)
                || self.active.iter().any(|exit| exit.id() == source.id)
            {
                continue;
            }
            let data = (source.element, source.frame, source.departure.sinks);
            if let Some(exit) = HostedExit::start(source.departure, data, now) {
                self.active.push(exit);
            }
        }
        self.active.retain_mut(|exit| {
            let id = exit.id();
            let mut gone = true;
            exit.sample(now, |&(element, frame, sinks), pose| {
                gone = !page.present(element, id);
                if gone && pose.opacity > 0. && pose.scale > 0. {
                    self.samples.push(Sample {
                        time: now,
                        id,
                        frame,
                        pose,
                        sinks,
                    });
                }
            }) && gone
        });
        if !self.active.is_empty() {
            *wake = Some(wake.map_or(FRAME, |t| t.min(FRAME)));
        }
        if !page.has_exit_styles() {
            return;
        }
        let mut at = 0;
        while let Some(command) = commands.get(at) {
            let start = at;
            at = match command.step {
                Step::Group { end, .. } if end as usize > at => end as usize,
                _ => at + 1,
            };
            let Some(element) = page.exit_owner(command.element) else {
                continue;
            };
            let fade = commands
                .get(start..at)
                .and_then(|steps| page.exit_fade(steps, now))
                .map(|fade| (start..at, fade));
            if let Some(last) = self.sources.last_mut()
                && last.element == element
                && last.end == start
            {
                last.end = at;
                last.fades.extend(fade);
                continue;
            }
            if self.sources.len() >= LIMIT {
                break;
            }
            let node = page.layout.tree.n(element);
            if matches!(node.kind, Kind::Media) {
                continue;
            }
            let Some(i) = page.instance(element).map(|i| i as usize) else {
                continue;
            };
            if let Some(departure) = page.departure(i, i, 0.) {
                self.sources.push(Source {
                    fades: fade.into_iter().collect(),
                    id: departure.element.0,
                    start,
                    end: at,
                    element,
                    frame: node.frame,
                    departure,
                });
            }
        }
    }
}
