use super::{Fill, Frame, Group, Item, Outline, Scene, Shape, Stage, stage};
use crate::desktop::{group, panes, window::staged_at};
use gpui::{AnyElement, App, AppContext, Bounds, Context, Entity, Hsla, IntoElement, Pixels, Render, StyleRefinement, Styled, Window, canvas, rgba};
use safer_ffi::prelude::*;
use std::ops::Range;

const NEAR: usize = 16;
const LONGEST: usize = 64;

#[derive(Clone, Copy, PartialEq)]
pub(super) struct Cycle {
    start: usize,
    len: usize,
    ahead: f64,
    every: f64,
}

#[derive(Clone, Copy, PartialEq)]
pub(super) struct Cycling {
    pub(super) item: usize,
    key: u64,
    cycle: Cycle,
}

impl Cycle {
    fn turn(&self, time: f64) -> f64 {
        ((time + self.ahead) / self.every).floor()
    }
}

impl Cycling {
    pub(super) fn color(&self, colors: &[u32], time: f64) -> Hsla {
        let Cycle { start, len, .. } = self.cycle;
        rgba(colors[start..][..len][self.cycle.turn(time).rem_euclid(len as f64) as usize]).into()
    }
}

impl Stage {
    pub(super) fn push_path(&mut self, outline: Outline, fill: Fill) {
        let (item, key, cycle) = (self.frame.items.len(), outline.key, self.cycle.take());
        self.push(None, Shape::Path(outline, fill));
        if let Some(cycle) = cycle && self.frame.items.len() > item {
            self.frame.cycles.push(Cycling { item, key, cycle });
        }
    }

    fn plays(&self) -> bool {
        let Frame { items, colors, cycles, .. } = &self.frame;
        let (mut at, mut depth) = (0, 0);
        cycles.iter().all(|cycling| {
            depth = depth_after(items.get(at..cycling.item).unwrap_or_default(), depth);
            at = cycling.item;
            match items.get(at).map(|item| &item.shape) {
                Some(Shape::Path(outline, Fill::Solid(color))) => {
                    depth == 0 && outline.key == cycling.key && *color == cycling.color(colors, staged_at()) && !self.layers.reads(&outline.area)
                }
                _ => false,
            }
        })
    }

    pub(super) fn end_cycles(&mut self) -> Option<f64> {
        self.cycle = None;
        if self.plays() {
            return None;
        }
        let next = next_turn(&self.frame.cycles, staged_at());
        self.frame.cycles.clear();
        next
    }
}

fn depth_after(items: &[Item], depth: usize) -> usize {
    items.iter().fold(depth, |depth, item| match item.shape {
        Shape::Group(Group::Keep { .. }, _) => depth + 1,
        Shape::Group(group, _) => depth.saturating_sub(group.reads()),
        _ => depth,
    })
}

fn next_turn(cycles: &[Cycling], time: f64) -> Option<f64> {
    cycles.iter().map(|Cycling { cycle, .. }| (cycle.turn(time) + 1.) * cycle.every - cycle.ahead).reduce(f64::min)
}

impl Scene {
    fn cycles(&self) -> &[Cycling] {
        self.frame.as_deref().map_or(&[], |f| f.cycles.as_slice())
    }

    pub(super) fn colors(&self) -> &[u32] {
        self.frame.as_deref().map_or(&[], |f| f.colors.as_slice())
    }

    pub(super) fn cycles_in(&self, range: &Range<usize>) -> &[Cycling] {
        let at = |item| self.cycles().partition_point(|cycling| cycling.item < item);
        &self.cycles()[at(range.start)..at(range.end)]
    }

    pub(super) fn items_alike(&self, other: &Self) -> bool {
        let (items, others) = (self.items(), other.items());
        if self.cycles().is_empty() {
            return items == others;
        }
        let mut turning = self.cycles().iter().peekable();
        items.len() == others.len()
            && items.iter().zip(others).enumerate().all(|(at, (a, b))| match (&a.shape, &b.shape) {
                (Shape::Path(line, _), Shape::Path(other, _)) if turning.next_if(|cycling| cycling.item == at).is_some() => {
                    a.clip == b.clip && a.curve == b.curve && line == other
                }
                _ => a == b,
            })
    }

    pub(super) fn cycles_alike(&self, other: &Self) -> bool {
        self.cycles() == other.cycles()
            && self.colors() == other.colors()
            && self.cycles().iter().all(|Cycling { cycle, .. }| cycle.turn(self.time) == cycle.turn(other.time))
    }

    pub fn next_turn(&self) -> Option<f64> {
        next_turn(self.cycles(), self.time)
    }

    pub fn turns_by(&self, time: f64) -> bool {
        self.cycles().iter().any(|Cycling { cycle, .. }| cycle.turn(time) > cycle.turn(self.time))
    }

    pub fn at(&self, time: f64) -> Self {
        Self { frame: self.frame.clone(), cursor: self.cursor, time }
    }

    fn shared(&self, other: &Self) -> Option<(usize, usize)> {
        if !self.cycles().is_empty() || !other.cycles().is_empty() || self.stops() != other.stops() {
            return None;
        }
        let (items, others) = (self.items(), other.items());
        let head = items.iter().zip(others).take_while(|(a, b)| a == b).count();
        let tail = items[head..].iter().rev().zip(others[head..].iter().rev()).take_while(|(a, b)| a == b).count();
        Some((head.saturating_sub(1), tail))
    }

    fn turning(&self) -> Vec<Range<usize>> {
        let mut turning: Vec<Range<usize>> = Vec::new();
        for Cycling { item, .. } in self.cycles() {
            match turning.last_mut() {
                Some(last) if item - last.end < NEAR => last.end = item + 1,
                _ => turning.push(*item..item + 1),
            }
        }
        turning
    }
}

struct Still {
    scene: Scene,
    items: Range<usize>,
}

impl Render for Still {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        let (scene, items) = (self.scene.clone(), self.items.clone());
        canvas(
            |_, _, _| {},
            move |_, _, window, cx| {
                panes::enter(window);
                if items.start == 0 {
                    group::begin_frame();
                }
                scene.paint_items(items, window, cx);
            },
        )
        .size_full()
    }
}

pub struct Steps {
    stills: Vec<Entity<Still>>,
    turning: Vec<Range<usize>>,
}

impl Steps {
    pub fn new(scene: &Scene, cx: &mut App) -> Self {
        Self::around(scene.turning(), scene, cx)
    }

    pub fn between(shown: &Scene, scene: &Scene, kept: Option<&Self>, cx: &mut App) -> Option<Self> {
        let (head, tail) = scene.shared(shown)?;
        let items = scene.items();
        let kept = kept.and_then(|kept| Some((kept, kept.turning.first()?.start, shown.items().len() - kept.turning.last()?.end))).filter(|(_, start, rest)| *start <= head && *rest <= tail);
        let (start, rest) = kept.map_or((head, tail), |(_, start, rest)| (start, rest));
        let changed = start..items.len() - rest;
        let is_plain = |item: &Item| matches!(item.shape, Shape::Quad(..) | Shape::Shadow(..) | Shape::Path(..) | Shape::Text(..) | Shape::Image(_) | Shape::Specks(_));
        if changed.len() * 4 > items.len() || !items[changed.clone()].iter().all(is_plain) || depth_after(&items[..start], 0) > 0 {
            return None;
        }
        Some(match kept {
            Some((kept, ..)) => Self { stills: kept.stills.clone(), turning: vec![changed] },
            None => Self::around(vec![changed], scene, cx),
        })
    }

    fn around(turning: Vec<Range<usize>>, scene: &Scene, cx: &mut App) -> Self {
        let starts = std::iter::once(0).chain(turning.iter().map(|items| items.end));
        let ends = turning.iter().map(|items| items.start).chain([scene.items().len()]);
        let stills = starts.zip(ends).map(|(start, end)| cx.new(|_| Still { scene: scene.clone(), items: start..end })).collect();
        Self { stills, turning }
    }

    pub fn prepaint(&self, bounds: Bounds<Pixels>, window: &mut Window, cx: &mut App) -> Vec<AnyElement> {
        let prepaint = |still: &Entity<Still>| {
            let mut element = still.clone().cached(StyleRefinement::default().size_full()).into_any_element();
            element.prepaint_as_root(bounds.origin, bounds.size.into(), window, cx);
            element
        };
        self.stills.iter().map(prepaint).collect()
    }

    pub fn paint(&self, scene: &Scene, stills: Vec<AnyElement>, window: &mut Window, cx: &mut App) {
        scene.show_cursor(window);
        let mut turning = self.turning.iter();
        for mut still in stills {
            still.paint(window, cx);
            if let Some(items) = turning.next() {
                scene.paint_items(items.clone(), window, cx);
            }
        }
    }
}

#[ffi_export]
pub fn loom_path_cycle(colors: c_slice::Ref<'_, u32>, time: f64, every: f64) -> bool {
    stage(|s| {
        let ahead = time - staged_at();
        if s.layers.is_open() || s.blend.is_some() || !s.stops.is_empty() || !(1..=LONGEST).contains(&colors.len()) || !ahead.is_finite() || !(every > 0.) {
            return false;
        }
        let start = s.frame.colors.len();
        s.frame.colors.extend_from_slice(&colors);
        s.cycle = Some(Cycle { start, len: colors.len(), ahead, every });
        true
    })
}
