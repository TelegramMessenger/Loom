use super::paint::Paint;
use super::theme::{Ink, Rgba};
use crate::layout::box_model::{Insets, Size};
use crate::layout::page::PageLayout;
use crate::layout::style::{Align, flag};
use crate::layout::tree::{Kind, NIL, bit};
use crate::model::Frame;

pub(super) const MAX_LAYERS: usize = 200_000;
pub(super) const MAX_DEPTH: usize = 512;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Grid {
    pub factor: f64,
    pub backing: f64,
}

impl Default for Grid {
    fn default() -> Self {
        Self { factor: 1.0, backing: 1.0 }
    }
}

impl Grid {
    fn density(self) -> f64 {
        self.backing * self.factor
    }

    fn stroke(self, width: f64) -> f64 {
        if width <= 0.0 {
            0.0
        } else if width <= 1.0 / self.backing {
            1.0 / self.density()
        } else if self.factor == 1.0 {
            width
        } else {
            (width * self.density()).round() / self.density()
        }
    }

    fn divider(self, mut ink: Frame, vertical: bool) -> Frame {
        let side = if vertical { &mut ink.width } else { &mut ink.height };
        if *side > 0.0 && *side <= 1.0 / self.backing {
            *side = 1.0 / self.density();
        }
        ink
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Op {
    Fill {
        frame: Frame,
        color: Rgba,
        radius: f64,
        ellipse: bool,
    },
    Corners {
        frame: Frame,
        color: Rgba,
    },
    Stroke {
        frame: Frame,
        color: Rgba,
        width: f64,
        radius: f64,
    },
    Text {
        frame: Frame,
        color: Rgba,
        align: Align,
    },
    Picture {
        frame: Frame,
        radius: f64,
    },
    Vector {
        frame: Frame,
        picture: u32,
        color: Rgba,
        tint: Option<Rgba>,
    },
}

impl Op {
    pub fn frame(&self) -> Frame {
        match *self {
            Self::Fill { frame, .. }
            | Self::Corners { frame, .. }
            | Self::Stroke { frame, .. }
            | Self::Text { frame, .. }
            | Self::Picture { frame, .. }
            | Self::Vector { frame, .. } => frame,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DisplayLayer {
    pub element: u32,
    pub instance: u32,
    pub frame: Frame,
    pub clip: Frame,
    pub opacity: f64,
    pub ops: u32,
}

#[derive(Default)]
pub struct Display {
    pub(crate) flights: Vec<super::FlightGroup>,
    pub layers: Vec<DisplayLayer>,
    pub ops: Vec<Op>,
    drawing: Option<Box<super::Scene>>,
    above: Vec<[f64; 2]>,
    order: Vec<u32>,
    overflow: bool,
    shown: Option<([u64; 5], Size, Grid)>,
}

impl Display {
    pub fn drawing(&self) -> Option<&super::Scene> {
        self.drawing.as_deref()
    }

    pub fn ops(&self, layer: usize) -> &[Op] {
        let first = self.layers[layer].ops as usize;
        let end = self.layers.get(layer + 1).map_or(self.ops.len(), |next| next.ops as usize);
        &self.ops[first..end]
    }

    pub fn surface(&self) -> Option<(Size, Grid)> {
        self.shown.map(|(_, size, grid)| (size, grid))
    }

    pub fn is_complete(&self) -> bool {
        !self.overflow && self.drawing.as_ref().is_none_or(|scene| scene.is_complete())
    }
}

pub(super) fn crossing(a: Frame, b: Frame) -> Frame {
    let (x, width) = crossing_axis(a.x, a.width, b.x, b.width);
    let (y, height) = crossing_axis(a.y, a.height, b.y, b.height);
    Frame { x, y, width, height }
}

fn crossing_axis(a: f64, a_size: f64, b: f64, b_size: f64) -> (f64, f64) {
    let a_end = a + a_size;
    let b_end = b + b_size;
    let start = a.max(b);
    let end = a_end.min(b_end);
    const SMALLEST_POSITIVE: f64 = f64::from_bits(1);
    let keep_a = (a >= b) & (a_end <= b_end);
    let keep_b = (b >= a) & (b_end <= a_end);
    let size = if keep_b { b_size } else { end - start };
    let size = if keep_a { a_size } else { size };
    let size = if end > start { size.max(SMALLEST_POSITIVE) } else { 0.0 };
    (start, size)
}

#[cfg(test)]
mod crossing_tests {
    use super::{crossing, empty};
    use crate::model::Frame;

    #[test]
    fn crossing_preserves_the_smallest_positive_width() {
        let a = Frame { x: 0.0, y: 0.0, width: 1.0, height: 1.0 };
        let b = Frame { width: f64::from_bits(1), ..a };
        assert_eq!(crossing(a, b).width.to_bits(), b.width.to_bits());
    }

    #[test]
    fn crossing_preserves_a_contained_size_on_each_axis() {
        let a = Frame { x: 10.2, y: 0.0, width: 3.4, height: 12.0 };
        let b = Frame { x: 0.0, y: 6.1, width: 20.0, height: 2.3 };

        for result in [crossing(a, b), crossing(b, a)] {
            assert_eq!(result.x.to_bits(), a.x.to_bits());
            assert_eq!(result.y.to_bits(), b.y.to_bits());
            assert_eq!(result.width.to_bits(), a.width.to_bits());
            assert_eq!(result.height.to_bits(), b.height.to_bits());
        }
    }

    #[test]
    fn crossing_subtracts_only_a_partially_clipped_size() {
        let a = Frame { x: 0.0, y: 0.0, width: 12.0, height: 12.0 };
        let b = Frame { x: 10.2, y: 6.1, width: 3.4, height: 2.3 };
        let result = crossing(a, b);

        assert_eq!(result.width.to_bits(), (12.0_f64 - b.x).to_bits());
        assert_eq!(result.height.to_bits(), b.height.to_bits());
    }

    #[test]
    fn crossing_keeps_empty_intervals_empty() {
        let a = Frame { x: 0.0, y: 0.0, width: 12.0, height: 12.0 };
        for x in [12.0, 13.0] {
            let b = Frame { x, y: 6.1, width: 3.4, height: 2.3 };
            assert!(empty(crossing(a, b)));
        }

        let a = Frame { x: 9_007_199_254_740_992.0, y: 0.0, width: 4.0, height: 12.0 };
        let b = Frame { x: a.x, y: 0.0, width: 0.5, height: 12.0 };
        assert!(empty(crossing(a, b)));
    }
}

pub(super) fn empty(frame: Frame) -> bool {
    !(frame.width > 0.0 && frame.height > 0.0)
}

pub(super) fn inset(frame: Frame, by: Insets) -> Frame {
    Frame {
        x: frame.x + by.leading,
        y: frame.y + by.top,
        width: (frame.width - (by.leading + by.trailing)).max(0.0),
        height: (frame.height - (by.top + by.bottom)).max(0.0),
    }
}

const NOWHERE: [f32; 4] = [f32::INFINITY, f32::INFINITY, f32::NEG_INFINITY, f32::NEG_INFINITY];
const EVERYWHERE: [f32; 4] = [f32::NEG_INFINITY, f32::NEG_INFINITY, f32::INFINITY, f32::INFINITY];

fn is_dyadic(value: f64) -> bool {
    value.abs() < 1e9 && (value * 1024.0).trunc() == value * 1024.0
}

fn below(value: f64) -> f32 {
    (value - value.abs() * 1e-6 - 0.01) as f32
}

fn beyond(value: f64) -> f32 {
    (value + value.abs() * 1e-6 + 0.01) as f32
}

fn around(frame: Frame) -> [f32; 4] {
    let (right, bottom) = (frame.x + frame.width, frame.y + frame.height);
    let sides = [below(frame.x), below(frame.y), beyond(right), beyond(bottom)];
    if sides.iter().any(|side| side.is_nan()) { EVERYWHERE } else { sides }
}

fn joined(a: [f32; 4], b: [f32; 4]) -> [f32; 4] {
    [a[0].min(b[0]), a[1].min(b[1]), a[2].max(b[2]), a[3].max(b[3])]
}

fn moved(reach: [f32; 4], by: [f64; 2]) -> [f32; 4] {
    if reach == NOWHERE || by == [0.0; 2] {
        return reach;
    }
    let [left, top, right, bottom] = reach.map(f64::from);
    let sides = [
        below(left + by[0]),
        below(top + by[1]),
        beyond(right + by[0]),
        beyond(bottom + by[1]),
    ];
    if sides.iter().any(|side| side.is_nan()) { EVERYWHERE } else { sides }
}

fn widened([left, top, right, bottom]: [f32; 4], by: f64) -> [f32; 4] {
    let by = by as f32;
    [left - by, top - by, right + by, bottom + by]
}

fn framed(reach: [f32; 4]) -> Frame {
    let [x, y, right, bottom] = reach.map(f64::from);
    Frame { x, y, width: right - x, height: bottom - y }
}

struct Scope {
    clip: Frame,
    ink: Ink,
    chosen: Option<u32>,
    origin: [f64; 2],
    exact: bool,
    skips: bool,
}

impl PageLayout {
    pub fn insets(&self, e: u32) -> Insets {
        let tree = &self.layout.tree;
        let mut padding = tree.style(e).padding;
        if tree.n(e).has(bit::RTL) {
            std::mem::swap(&mut padding.leading, &mut padding.trailing);
        }
        padding
    }

    pub fn paint(&self, e: u32) -> &Paint {
        &self.paints[e as usize]
    }

    pub fn display_at(&mut self, stage: super::Stage, viewport: Size, grid: Grid, into: &mut Display) -> bool {
        let mut drawing = into.drawing.take();
        let mut entrance_wake = None;
        self.tick_rows(stage.time);
        self.matching.begin(stage, viewport, grid);
        self.begin_entrances(Some(stage), viewport, grid, &mut entrance_wake);
        let flights = self.has_entrances() || !self.row_flights.is_empty() || !into.flights.is_empty();
        if flights {
            into.shown = None;
        }
        let flat = self.display(viewport, grid, into);
        self.matching.end();
        if self.effects.is_empty() && !into.layers.iter().any(|layer| matches!(self.layout.tree.n(layer.element).kind, Kind::Scene3D | Kind::Chart | Kind::ChartPreview | Kind::ChartLegend)) {
            return flat || drawing.is_some();
        }
        let scene = drawing.get_or_insert_with(Default::default);
        let changed = self.stage_scene(Some(stage), viewport, grid, scene, Some(entrance_wake), flights);
        into.drawing = drawing;
        changed || flat
    }

    pub fn display(&mut self, viewport: Size, grid: Grid, into: &mut Display) -> bool {
        into.drawing = None;
        let shown = Some((self.stamp(), viewport, grid));
        if into.shown == shown {
            return false;
        }
        into.shown = shown;
        into.flights.clear();
        into.layers.clear();
        into.ops.clear();
        into.above.clear();
        into.order.clear();
        into.overflow = false;
        let clip = Frame {
            x: 0.0,
            y: 0.0,
            width: viewport.width,
            height: viewport.height,
        };
        if self.root() != NIL {
            self.reaches.resize(self.paints.len(), [0.0; 4]);
            let scope = Scope {
                clip,
                ink: Ink::NONE,
                chosen: None,
                origin: [0.0; 2],
                exact: true,
                skips: true,
            };
            self.show_element(self.root(), &scope, grid, into);
            debug_assert!(self.shows_everything(scope, grid, into));
        }
        true
    }

    fn shows_everything(&mut self, scope: Scope, grid: Grid, shown: &Display) -> bool {
        let mut all = Display::default();
        self.show_element(self.root(), &Scope { skips: false, ..scope }, grid, &mut all);
        all.overflow || all.layers == shown.layers && all.ops == shown.ops
    }

    fn show_element(&mut self, e: u32, scope: &Scope, grid: Grid, into: &mut Display) {
        let entrance = self.entrances.pose(e);
        if entrance.is_some() || self.matching.named(e) || self.row_flight(e).is_some() {
            let mut frame = self.layout.tree.n(e).frame;
            for by in into.above.iter().rev() {
                frame.x += by[0];
                frame.y += by[1];
            }
            if scope.skips && self.matching.named(e) {
                let curve = self.effects.get(&e).and_then(|fx| fx.motions.as_ref()).and_then(|m| m.moves());
                self.matching.sample(e, frame, curve);
            }
            let mut matched = self.matching.transform(e);
            if let Some(swipe) = self.row_flight(e) {
                let instance = self.instance_of(e);
                swipe.buttons(frame, |clip,shell,color| {
                    if into.layers.len() >= MAX_LAYERS { into.overflow=true; return; }
                    into.layers.push(DisplayLayer {element:e,instance,frame:shell.frame,clip:crossing(scope.clip,clip),opacity:1.,ops:into.ops.len() as u32});
                    into.ops.push(Op::Fill {frame:shell.frame,color,radius:shell.radii[0],ellipse:false});
                });
                let shift=super::Affine::moved(swipe.offset(),0.);
                matched=Some(matched.map_or(shift,|t|t.then(shift)));
            }
            if entrance.is_none() && matched.is_none() {
                return self.show_body(e, scope, grid, into);
            }
            let first = into.layers.len() as u32;
            let index = into.flights.len();
            let mut group = self.flight_group(e, entrance.unwrap_or(loom_motion::element_transition::Pose { opacity:1., scale:1.,offset:Default::default(),blur_own:1.,blur_radius:0. }), frame, first);
            if let Some(t) = matched { group.transform = group.transform.then(t); }
            into.flights.push(group);
            self.show_body(e, scope, grid, into);
            let count = into.layers.len() as u32 - first;
            if count == 0 {
                into.flights.truncate(index);
            } else {
                into.flights[index].count = count;
                into.flights[index].next = into.flights.len();
            }
        } else {
            self.show_body(e, scope, grid, into);
        }
    }

    fn show_body(&mut self, e: u32, scope: &Scope, grid: Grid, into: &mut Display) {
        let node = self.layout.tree.n(e);
        let (kind, own, leaf) = (node.kind, node.frame, node.kids.count == 0);
        if self.layout.tree.style(e).has(flag::HIDDEN) {
            return;
        }
        if into.layers.len() >= MAX_LAYERS || into.above.len() >= MAX_DEPTH {
            into.overflow = true;
            return;
        }
        if !leaf
            && scope.skips
            && !self.entrances.affects_reach(e)
            && !self.reaches_into(e, scope.clip, scope.origin)
            && !(self.matching.watches() && self.layout.tree.n(e).has(bit::ROAMS))
        {
            return;
        }
        let mut frame = own;
        if scope.exact && is_dyadic(own.x) && is_dyadic(own.y) {
            frame.x += scope.origin[0];
            frame.y += scope.origin[1];
        } else {
            for by in into.above.iter().rev() {
                frame.x += by[0];
                frame.y += by[1];
            }
        }
        let clip = scope.clip;
        let paint = &self.paints[e as usize];
        let foreground = paint.foreground.or(scope.ink);
        let transparent = kind.transparent();
        if !transparent && !empty(frame) && !empty(crossing(frame, clip)) {
            into.layers.push(DisplayLayer {
                element: e,
                instance: self.instance_of(e),
                frame,
                clip,
                opacity: paint.opacity,
                ops: into.ops.len() as u32,
            });
            self.draw(e, kind, paint, frame, foreground, grid, &mut into.ops);
        }
        if leaf {
            return;
        }
        let scrolls = matches!(kind, Kind::Scroll | Kind::HScroll);
        let next = if paint.clips || scrolls { crossing(clip, frame) } else { clip };
        if empty(next) {
            return;
        }
        let mut inner = Scope {
            clip: next,
            ink: foreground,
            chosen: match kind {
                Kind::Fits => Some(self.layout.tree.chosen(e)),
                _ if transparent => scope.chosen,
                _ => None,
            },
            ..*scope
        };
        if !transparent {
            let offset = if scrolls { self.layout.tree.offset(e) } else { Default::default() };
            let by = [own.x - offset.x, own.y - offset.y];
            inner.origin = [scope.origin[0] + by[0], scope.origin[1] + by[1]];
            inner.exact &= by.into_iter().all(is_dyadic);
            into.above.push(by);
        }
        let children = self.layout.tree.children(e);
        let first = into.order.len();
        into.order.extend_from_slice(children);
        if children.iter().any(|&child| self.paints[child as usize].depth != 0.0) {
            let depth = |e: u32| self.paints[e as usize].depth;
            into.order[first..].sort_by(|&a, &b| depth(a).total_cmp(&depth(b)));
        }
        for at in first..into.order.len() {
            let child = into.order[at];
            if inner.chosen.is_none_or(|chosen| self.holds(child, chosen)) {
                self.show_element(child, &inner, grid, into);
            }
        }
        into.order.truncate(first);
        if !transparent {
            into.above.pop();
        }
    }

    pub(super) fn reaches_into(&mut self, e: u32, clip: Frame, origin: [f64; 2]) -> bool {
        let [x, y] = [clip.x - origin[0], clip.y - origin[1]];
        let [left, top, right, bottom] = self.reach(e, 0).map(f64::from);
        !(right < x || bottom < y || left > x + clip.width || top > y + clip.height)
    }

    fn reach(&mut self, e: u32, depth: usize) -> [f32; 4] {
        let node = self.layout.tree.n(e);
        if node.has(bit::REACHED) {
            return self.reaches[e as usize];
        }
        let (kind, frame, count) = (node.kind, node.frame, node.kids.len());
        let scrolls = matches!(kind, Kind::Scroll | Kind::HScroll);
        let transparent = kind.transparent();
        let mut reach = if transparent || empty(frame) { NOWHERE } else { around(frame) };
        let mut roams = false;
        let hidden = self.layout.tree.style(e).has(flag::HIDDEN);
        if hidden {
            reach = NOWHERE;
        } else if depth >= MAX_DEPTH {
            return EVERYWHERE;
        } else if !scrolls && !(self.paints[e as usize].clips && self.clips_children(e, kind)) {
            let by = if transparent { [0.0; 2] } else { [frame.x, frame.y] };
            for at in 0..count {
                let child = self.layout.tree.children(e)[at];
                let inner = self.reach(child, depth + 1);
                reach = joined(reach, moved(inner, by));
                roams |= self.layout.tree.n(child).has(bit::ROAMS);
            }
        }
        roams |= !hidden && (self.movers.covers(e) || self.effects.get(&e).is_some_and(|effects| effects.roams()));
        if !roams && !transparent && reach != NOWHERE {
            if let Some(effects) = self.effects.get(&e) {
                reach = widened(reach, effects.spread());
            }
            if let Some(pose) = self.posed(e, frame) {
                reach = joined(reach, around(pose.bounds(framed(reach))));
            }
        }
        let node = self.layout.tree.m(e);
        node.bits = node.bits & !bit::ROAMS | bit::REACHED | if roams { bit::ROAMS } else { 0 };
        self.reaches[e as usize] = reach;
        reach
    }

    pub(crate) fn holds(&self, e: u32, chosen: u32) -> bool {
        let tree = &self.layout.tree;
        e == chosen
            || tree.n(e).kind.transparent()
                && !tree.style(e).has(flag::HIDDEN)
                && tree.children(e).iter().any(|&child| self.holds(child, chosen))
    }

    #[allow(clippy::too_many_arguments)]
    fn draw(
        &self,
        e: u32,
        kind: Kind,
        paint: &Paint,
        frame: Frame,
        foreground: Ink,
        grid: Grid,
        ops: &mut Vec<Op>,
    ) {
        let theme = &self.theme;
        let r = frame;
        let half = r.width.min(r.height) / 2.0;
        let shown = |ink: Ink| ink.shown().map(|ink| theme.rgba(ink));
        let radius = if paint.radius == 0.0 {
            crate::controls::field_display::default_radius(kind, frame)
        } else {
            paint.radius
        };
        match kind {
            Kind::Circle | Kind::Rect => {
                if let Some(color) = shown(paint.background.or(paint.foreground)) {
                    let circle = kind == Kind::Circle;
                    ops.push(Op::Fill {
                        frame: r,
                        color,
                        radius: if circle { half } else { paint.radius },
                        ellipse: circle && r.width == r.height,
                    });
                }
            }
            Kind::Divider => ops.extend(self.content_op(e, kind, paint, frame, foreground, grid)),
            _ => {
                let color = crate::controls::field_display::surface(kind, paint.background, theme)
                    .or_else(|| shown(paint.background));
                if let Some(color) = color {
                    ops.push(if paint.corners {
                        Op::Corners { frame: r, color }
                    } else {
                        Op::Fill {
                            frame: r,
                            color,
                            radius,
                            ellipse: false,
                        }
                    });
                }
            }
        }
        if paint.border > 0.0 {
            ops.push(Op::Stroke {
                frame: r,
                color: theme.color(paint.border_ink, "separator"),
                width: grid.stroke(paint.border),
                radius: if kind == Kind::Circle { half } else { radius },
            });
        }
        if kind != Kind::Divider {
            ops.extend(self.content_op(e, kind, paint, frame, foreground, grid));
        }
    }

    #[inline(always)]
    pub(super) fn content_op(
        &self,
        e: u32,
        kind: Kind,
        paint: &Paint,
        frame: Frame,
        foreground: Ink,
        grid: Grid,
    ) -> Option<Op> {
        let theme = &self.theme;
        Some(match kind {
            Kind::Divider => {
                let row = matches!(
                    self.layout.tree.host_kind(e),
                    Some(Kind::HStack | Kind::Button | Kind::HList | Kind::HScroll)
                );
                Op::Fill {
                    frame: grid.divider(inset(frame, self.insets(e)), row),
                    color: theme.color(paint.foreground.or(paint.background), "separator"),
                    radius: 0.0,
                    ellipse: false,
                }
            }
            Kind::Text => Op::Text {
                frame,
                color: theme.color(foreground, "text"),
                align: match paint.align {
                    align if paint.natural || !self.layout.tree.n(e).has(bit::RTL) => align,
                    Align::Start => Align::End,
                    Align::End => Align::Start,
                    align => align,
                },
            },
            Kind::Image => {
                let half = frame.width.min(frame.height) / 2.0;
                Op::Picture { frame, radius: if paint.clips { paint.radius.min(half) } else { 0.0 } }
            }
            Kind::Svg if (paint.vector as usize) < self.pictures => Op::Vector {
                frame: inset(frame, self.insets(e)),
                picture: paint.vector,
                color: theme.color(foreground, "text"),
                tint: paint.tint.shown().map(|ink| theme.rgba(ink)),
            },
            _ => return None,
        })
    }
}
