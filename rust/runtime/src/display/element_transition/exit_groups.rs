use super::{Departure, FRAME, Grid, InstanceId, Kind, NIL, PageLayout, Size, Stage};
use crate::display::{
    ExitOpacity,
    keyframes::{Channel, ExitScale},
};
use crate::{
    display::{Command, Effect, Step},
    model::Frame,
    page::hosted::HostedExit,
};
use loom_motion::element_transition::Pose;
use std::{ops::Range, sync::Arc};

mod memory;

const LIMIT: usize = 512;

type Host = Option<(u32, u64)>;

pub struct Source {
    pub scope: usize,
    scale: Option<ExitScale>,
    host: Host,
    parent: Host,
    pub fades: Vec<(Range<usize>, ExitOpacity)>,
    pub id: u64,
    pub start: usize,
    pub end: usize,
    element: u32,
    frame: Frame,
    departure: Arc<Departure>,
}

#[derive(Clone, Copy)]
pub struct Sample {
    pub zoom: Option<(f64, [f64; 2])>,
    pub host: Option<u32>,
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
    active: Vec<HostedExit<(u32, Frame, bool, Host, Option<ExitScale>, Host)>>,
    screen: Option<(InstanceId, Size, Grid)>,
    time: f64,
    memory: memory::Memory,
}

impl PageLayout {
    pub(crate) fn has_exit_styles(&self) -> bool {
        !self.entrances.styles.is_empty() || self.structural_animation > 0.
    }

    fn exit_scale(&self, command: &Command, element: u32, time: f64) -> Option<ExitScale> {
        let Step::Group {
            effect: Effect::Transform(t),
            ..
        } = command.step
        else {
            return None;
        };
        if command.element != element
            || t.a <= 0.
            || t.a != t.d
            || t.b != 0.
            || t.c != 0.
            || self
                .effects
                .get(&element)?
                .motions
                .as_ref()?
                .scrub
                .is_some()
        {
            return None;
        }
        let track = self.movers.channel_track(element, Channel::Scale)?;
        let frame = self.layout.tree.n(element).frame;
        let center = [
            t.tx + t.a * (frame.x + frame.width / 2.),
            t.ty + t.d * (frame.y + frame.height / 2.),
        ];
        ExitScale::capture(track, time, center)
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
        let track = self.movers.channel_track(leaf.element, Channel::Opacity)?;
        ExitOpacity::capture(track, time)
    }

    fn exit_owner(&self, mut e: u32, host: Host) -> Option<u32> {
        let mut owner = None;
        let mut conditional = None;
        let mut child = None;
        while e != NIL && host.is_none_or(|(stop, _)| stop != e) {
            if self.entrances.has_style(e) {
                owner = Some(e);
            }
            let node = self.layout.tree.n(e);
            if !node.kind.transparent() {
                child = Some(e);
            } else if node.kind == Kind::Conditional && self.structural_animation > 0. {
                conditional = child;
            }
            e = node.parent;
        }
        owner.or(conditional)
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
        let changed = self.memory.begin(page, &mut self.sources);
        for source in self.memory.former.iter_mut().filter(|_| changed) {
            if self.active.len() >= LIMIT
                || page.present(source.element, source.id)
                || self.active.iter().any(|exit| exit.id() == source.id)
            {
                continue;
            }
            let data = (
                source.element,
                source.frame,
                source.departure.sinks,
                source.host,
                source.scale.take(),
                source.parent,
            );
            if let Some(exit) = HostedExit::start(source.departure.as_ref().clone(), data, now) {
                self.active.push(exit);
            }
        }
        self.active.retain_mut(|exit| {
            let id = exit.id();
            let mut gone = true;
            exit.sample(
                now,
                |&(element, frame, sinks, host, ref zoom, owner), pose| {
                    gone = !page.present(element, id)
                        && owner.is_none_or(|(parent, key)| page.present(parent, key))
                        && host.is_none_or(|(parent, key)| page.present(parent, key));
                    if gone && pose.opacity > 0. && pose.scale > 0. {
                        self.samples.push(Sample {
                            host: host.map(|(e, _)| e),
                            zoom: zoom.as_ref().and_then(|scale| scale.sample(now)),
                            time: now,
                            id,
                            frame,
                            pose,
                            sinks,
                        });
                    }
                },
            ) && gone
        });
        if !self.active.is_empty() {
            *wake = Some(wake.map_or(FRAME, |t| t.min(FRAME)));
        }
        if !page.has_exit_styles() {
            return;
        }
        let mut pending = Vec::new();
        let mut scope = (0, commands.len(), None);
        loop {
            let (first, end, host) = scope;
            let mut at = first;
            while at < end
                && let Some(command) = commands.get(at)
            {
                let start = at;
                at = match command.step {
                    Step::Group { end, .. } if end as usize > at => end as usize,
                    _ => at + 1,
                };
                if let Step::Group {
                    effect: Effect::Clip(shell),
                    ..
                } = command.step
                    && shell.radii == [0.; 4]
                    && start + 1 < at
                    && at <= end
                    && pending.len() < LIMIT
                {
                    let parent = command.element;
                    pending.push((start + 1, at, Some((parent, page.identity(parent).0))));
                }
                let Some(element) = self.memory.owner(page, command.element, host) else {
                    continue;
                };
                let fade = commands
                    .get(start..at)
                    .and_then(|steps| page.exit_fade(steps, now))
                    .map(|fade| (start..at, fade));
                if let Some(last) = self.sources.last_mut()
                    && last.scope == first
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
                let duration = if page.entrances.has_style(element) {
                    0.
                } else {
                    page.structural_animation
                };
                if let Some(departure) = self.memory.departure(page, element, i, duration, self.sources.len()) {
                    self.sources.push(Source {
                        scale: page.exit_scale(command, element, now),
                        scope: first,
                        host,
                        parent: page
                            .layout
                            .tree
                            .host(element)
                            .map(|e| (e, page.identity(e).0)),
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
            let Some(next) = pending.pop() else { break };
            scope = next;
        }
    }
}
