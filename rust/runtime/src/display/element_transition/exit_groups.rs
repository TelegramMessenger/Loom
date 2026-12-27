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
const TRAIL: usize = 64;

type Host = Option<(u32, u64)>;

#[derive(Clone, Copy)]
struct Row {
    list: (u32, u64),
    child: (u32, u64),
    key: u64,
}

type Followers = Arc<[(u32, u64)]>;

struct Place {
    scope: usize,
    host: Option<u32>,
    start: usize,
    element: u32,
    id: u64,
}

pub struct Source {
    pub scope: usize,
    scale: Option<ExitScale>,
    host: Host,
    parent: Host,
    parent_origin: [f64; 2],
    pub fades: Vec<(Range<usize>, ExitOpacity)>,
    pub matched: Vec<(Range<usize>, u32)>,
    pub id: u64,
    pub start: usize,
    pub end: usize,
    element: u32,
    frame: Frame,
    departure: Arc<Departure>,
    row: Option<Row>,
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
    pub before: Option<usize>,
    pub scope: Option<usize>,
}

impl Sample {
    fn painted_at(&self, commands: &[Command]) -> usize {
        let end = || commands.iter().rev().find_map(|command| match command.step {
            Step::Group { effect: Effect::Clip(_), end } if Some(command.element) == self.host => Some(end as usize),
            _ => None,
        });
        self.before.or_else(end).unwrap_or(commands.len())
    }
}

#[derive(Default)]
pub struct ExitGroups {
    pub sources: Vec<Source>,
    pub samples: Vec<Sample>,
    pub skipped: Vec<(u64, u32)>,
    active: Vec<HostedExit<(u32, Frame, bool, Host, Option<ExitScale>, Host, [f64; 2], Followers)>>,
    places: Vec<Place>,
    trails: Vec<Followers>,
    taken: Vec<(u64, u32)>,
    taken_parts: Vec<(u64, u32, Option<u32>)>,
    screen: Option<(InstanceId, Size, Grid)>,
    time: f64,
    memory: memory::Memory,
}

impl PageLayout {
    pub(crate) fn has_exit_styles(&self) -> bool {
        !self.entrances.styles.is_empty() || self.structural_animation > 0. || self.animates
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

    fn matched_owner(&self, mut e: u32, stop: u32) -> Option<u32> {
        if !self.matching.watches() {
            return None;
        }
        while e != NIL && e != stop {
            if self.matching.named(e) {
                return Some(e);
            }
            e = self.layout.tree.n(e).parent;
        }
        None
    }

    fn exit_owner(&self, mut e: u32, host: Host) -> Option<u32> {
        while e != NIL && host.is_none_or(|(stop, _)| stop != e) {
            if self.entrances.has_style(e) || self.leaves_alone(e) {
                return Some(e);
            }
            e = self.layout.tree.n(e).parent;
        }
        None
    }

    pub(super) fn leaves_alone(&self, e: u32) -> bool {
        let tree = &self.layout.tree;
        if tree.n(e).kind.transparent() || self.structural_animation <= 0. && !self.animates {
            return false;
        }
        let mut at = tree.n(e).parent;
        let mut found = false;
        while at != NIL {
            let kind = tree.n(at).kind;
            if !kind.transparent() {
                let swaps = matches!(self.watched.get(&at), Some(super::super::Watched::Children { .. }));
                return found && !swaps;
            }
            found |= matches!(kind, Kind::Conditional | Kind::ForEach);
            at = tree.n(at).parent;
        }
        found
    }

    fn placed_frame(&self, element: u32) -> Frame {
        let own = self.layout.tree.n(element).frame;
        match self.movers.shown(element) {
            Some(shown) => {
                let layer = self.layer(element, own);
                Frame {
                    x: own.x + shown.frame.x - layer.x,
                    y: own.y + shown.frame.y - layer.y,
                    width: own.width + shown.frame.width - layer.width,
                    height: own.height + shown.frame.height - layer.height,
                }
            }
            None => own,
        }
    }

    fn content_origin(&self, mut element: u32) -> [f64; 2] {
        let tree = &self.layout.tree;
        let mut origin = [0., 0.];
        while element != NIL {
            let node = tree.n(element);
            if !node.kind.transparent() {
                let arrival = self.matching.arriving_frame(element);
                let frame = arrival.unwrap_or_else(|| self.placed_frame(element));
                let turn = self.movers.shown(element).map_or_else(|| self.turn(element), |shown| shown.turn);
                origin[0] += frame.x + turn.offset[0];
                origin[1] += frame.y + turn.offset[1];
                if matches!(node.kind, Kind::Scroll | Kind::HScroll) {
                    let offset = tree.offset(element);
                    let slide = self.movers.updates.slide(element);
                    origin[0] -= offset.x + slide[0];
                    origin[1] -= offset.y + slide[1];
                }
                if arrival.is_some() {
                    break;
                }
            }
            element = node.parent;
        }
        origin
    }

    fn shown_frame(&self, element: u32) -> Frame {
        let tree = &self.layout.tree;
        let own = tree.n(element).frame;
        let layer = self.layer(element, own);
        if let Some(arrival) = self.matching.arriving_frame(element) {
            return Frame {
                x: arrival.x + (layer.x - own.x),
                y: arrival.y + (layer.y - own.y),
                width: (arrival.width + (layer.width - own.width)).max(0.),
                height: (arrival.height + (layer.height - own.height)).max(0.),
            };
        }
        let mut frame = self.movers.shown(element).map_or(layer, |shown| shown.frame);
        let origin = self.content_origin(tree.n(element).parent);
        frame.x += origin[0];
        frame.y += origin[1];
        frame
    }

    fn row_around(&self, mut e: u32) -> Option<Row> {
        let tree = &self.layout.tree;
        loop {
            let parent = tree.n(e).parent;
            if parent == NIL {
                return None;
            }
            if tree.is_lazy(parent) {
                let key = self.row_key(parent, tree.n(e).row)?;
                let id = |e| (e, self.identity(e).0);
                return Some(Row { list: id(parent), child: id(e), key });
            }
            e = parent;
        }
    }

    fn only_out_of_sight(&self, row: &Row) -> bool {
        let there = |(element, id)| self.present(element, id);
        there(row.list) && !there(row.child) && self.holds_row_key(row.list.0, row.key)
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

    pub(crate) fn leaves_from(&self, element: u32) -> bool {
        self.sources.iter().any(|source| source.host.is_some_and(|(host, _)| host == element))
            || self.samples.iter().any(|sample| sample.host == Some(element))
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
        self.skipped.clear();
        self.trails.clear();
        let Some(stage) =
            stage.filter(|s| s.time.is_finite() && !s.reduces_motion && page.root() != NIL)
        else {
            self.sources.clear();
            self.places.clear();
            self.active.clear();
            self.taken.clear();
            self.taken_parts.clear();
            self.screen = None;
            return;
        };
        let now = stage.time;
        let screen = Some((page.identity(page.root()), size, grid));
        if self.screen != screen || now < self.time {
            self.active.clear();
            self.sources.clear();
            self.taken.clear();
            self.taken_parts.clear();
        }
        self.time = now;
        self.screen = screen;
        let changed = self.memory.begin(page, &mut self.sources);
        let places = std::mem::take(&mut self.places);
        let update = page.update_duration();
        for (id, _) in self.taken.drain(..) {
            self.active.retain(|exit| exit.id() != id);
        }
        for (_, _, arrival) in &mut self.taken_parts {
            *arrival = None;
        }
        for source in self.memory.former.iter_mut().filter(|_| changed) {
            if self.active.len() >= LIMIT
                || page.present(source.element, source.id)
                || source.row.is_some_and(|row| page.only_out_of_sight(&row))
                || self.active.iter().any(|exit| exit.id() == source.id)
            {
                continue;
            }
            let mut origin = source.parent_origin;
            if let Some((parent, key)) = source.parent
                && page.present(parent, key)
            {
                let carried = page.exit_carry(parent);
                origin[0] -= carried[0];
                origin[1] -= carried[1];
            }
            let data = (
                source.element,
                source.frame,
                source.departure.sinks,
                source.host,
                source.scale.take(),
                source.parent,
                origin,
                followers(&places, source),
            );
            if let Some(exit) = HostedExit::start(source.departure.as_ref().clone().during(update), data, now) {
                self.active.push(exit);
                self.taken.extend(page.matching.taker(source.element).map(|new| (source.id, new)));
                for &(_, matched) in &source.matched {
                    if let Some(new) = page.matching.taker(matched)
                        && !self.taken_parts.iter().any(|&(id, m, _)| id == source.id && m == matched)
                    {
                        self.taken_parts.push((source.id, matched, Some(new)));
                    }
                }
            }
        }
        self.active.retain_mut(|exit| {
            let id = exit.id();
            let mut gone = true;
            exit.sample(
                now,
                |&(element, frame, sinks, host, ref zoom, owner, origin, ref trail), mut pose| {
                    gone = !page.present(element, id)
                        && owner.is_none_or(|(parent, key)| page.present(parent, key))
                        && host.is_none_or(|(parent, key)| page.present(parent, key));
                    if gone && pose.opacity > 0. && pose.scale > 0. {
                        if let Some((parent, _)) = owner {
                            let current = page.content_origin(parent);
                            pose.offset.x += current[0] - origin[0];
                            pose.offset.y += current[1] - origin[1];
                        }
                        self.samples.push(Sample {
                            host: host.map(|(e, _)| e),
                            zoom: zoom.as_ref().and_then(|scale| scale.sample(now)),
                            time: now,
                            id,
                            frame,
                            pose,
                            sinks,
                            before: None,
                            scope: None,
                        });
                        self.trails.push(trail.clone());
                    }
                },
            ) && gone
        });
        self.taken_parts.retain(|&(id, _, _)| self.active.iter().any(|exit| exit.id() == id));
        if !self.active.is_empty() {
            *wake = Some(wake.map_or(FRAME, |t| t.min(FRAME)));
        }
        let tracks = page.has_exit_styles();
        if !tracks && self.samples.is_empty() && self.taken.is_empty() && self.taken_parts.is_empty() {
            return;
        }
        let mut pending = Vec::new();
        let (mut chain, mut open) = (Vec::new(), Vec::<(u32, Option<usize>)>::new());
        let mut scope = (0, commands.len(), None, None);
        loop {
            let (first, end, host, stop) = scope;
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
                    effect: Effect::Clip(_),
                    ..
                } = command.step
                    && start + 1 < at
                    && at <= end
                    && pending.len() < LIMIT
                {
                    let parent = command.element;
                    let clip = Some((parent, page.identity(parent).0));
                    pending.push((start + 1, at, clip, clip));
                }
                if at <= end && pending.len() < LIMIT && commands.get(start..at).is_some_and(only_shifts) {
                    pending.push((start + 1, at, host, Some((command.element, 0))));
                }
                if self.places.last().is_none_or(|last| last.scope != first || last.element != command.element) {
                    let (element, id) = (command.element, page.identity(command.element).0);
                    self.places.push(Place { scope: first, host: host.map(|(e, _)| e), start, element, id });
                }
                if !tracks {
                    continue;
                }
                chain.clear();
                let mut from = command.element;
                while let Some(owner) = self.memory.owner(page, from, stop) {
                    chain.push(owner);
                    from = page.layout.tree.n(owner).parent;
                    if from == NIL {
                        break;
                    }
                }
                if chain.is_empty() {
                    open.clear();
                    continue;
                }
                let fade = commands
                    .get(start..at)
                    .and_then(|steps| page.exit_fade(steps, now))
                    .map(|fade| (start..at, fade));
                let kept = open.iter().zip(chain.iter().rev()).take_while(|((element, _), owner)| element == *owner).count();
                open.truncate(kept);
                for (_, source) in &open {
                    if let Some(source) = source.and_then(|index| self.sources.get_mut(index)) {
                        source.end = at;
                        source.fades.extend(fade.clone());
                        if let Some(matched) = page.matched_owner(command.element, source.element) {
                            record_matched(&mut source.matched, start..at, matched);
                        }
                    }
                }
                for &element in chain.iter().rev().skip(kept) {
                    let index = self.source(page, element, command, (first, host), start..at, now);
                    if let Some(source) = index.and_then(|index| self.sources.get_mut(index)) {
                        source.fades.extend(fade.clone());
                        if let Some(matched) = page.matched_owner(command.element, source.element) {
                            record_matched(&mut source.matched, start..at, matched);
                        }
                    }
                    open.push((element, index));
                }
            }
            open.clear();
            let Some(next) = pending.pop() else { break };
            scope = next;
        }
        self.places.sort_by_key(|place| place.start);
        for (sample, trail) in self.samples.iter_mut().zip(&self.trails).filter(|(sample, _)| !sample.sinks) {
            let place = trail.iter().find_map(|&(element, id)| {
                self.places.iter().find(|place| place.host == sample.host && place.element == element && place.id == id)
            });
            (sample.before, sample.scope) = place.map(|place| (place.start, place.scope)).unzip();
        }
        for &(id, new) in &self.taken {
            let arrival = commands.iter().position(|command| command.element == new).unwrap_or(commands.len());
            self.samples.retain(|sample| sample.id != id || sample.painted_at(commands) <= arrival);
        }
        for &(id, matched, arrival) in &self.taken_parts {
            let skip = match arrival {
                None => true,
                Some(new) => {
                    let arrival = commands.iter().position(|command| command.element == new).unwrap_or(commands.len());
                    self.samples.iter().any(|sample| sample.id == id && sample.painted_at(commands) > arrival)
                }
            };
            if skip {
                self.skipped.push((id, matched));
            }
        }
    }

    fn source(
        &mut self,
        page: &PageLayout,
        element: u32,
        command: &Command,
        (scope, host): (usize, Host),
        range: Range<usize>,
        now: f64,
    ) -> Option<usize> {
        let node = page.layout.tree.n(element);
        if self.sources.len() >= LIMIT || matches!(node.kind, Kind::Media) {
            return None;
        }
        let instance = page.instance(element)? as usize;
        let duration = if page.entrances.has_style(element) { 0. } else { page.structural_animation };
        let index = self.sources.len();
        let departure = self.memory.departure(page, element, instance, duration, index)?;
        let parent = page.layout.tree.host(element).map(|e| (e, page.identity(e).0));
        let parent_origin = parent.map_or([0.; 2], |(parent, _)| page.content_origin(parent));
        self.sources.push(Source {
            scale: page.exit_scale(command, element, now),
            scope,
            host,
            parent,
            parent_origin,
            fades: Vec::new(),
            matched: Vec::new(),
            id: departure.element.0,
            start: range.start,
            end: range.end,
            element,
            frame: page.shown_frame(element),
            row: page.row_around(element),
            departure,
        });
        Some(index)
    }
}

fn record_matched(matched: &mut Vec<(Range<usize>, u32)>, range: Range<usize>, element: u32) {
    if let Some((last, id)) = matched.last_mut()
        && *id == element
        && last.end == range.start
    {
        last.end = range.end;
    } else {
        matched.push((range, element));
    }
}

fn only_shifts(steps: &[Command]) -> bool {
    let [Command { step: Step::Group { effect: Effect::Transform(by), .. }, element, .. }, next, ..] = steps else { return false };
    let dresses = matches!(next.step, Step::Group { effect: Effect::Project { .. } | Effect::Mix(_) | Effect::Opacity(_) | Effect::Blur(_), .. });
    (by.a, by.b, by.c, by.d) == (1., 0., 0., 1.) && (next.element != *element || !dresses)
}

fn followers(places: &[Place], source: &Source) -> Followers {
    let after = places.iter().filter(|place| place.host == source.host.map(|(e, _)| e) && place.start >= source.end);
    after.take(TRAIL).map(|place| (place.element, place.id)).collect()
}
