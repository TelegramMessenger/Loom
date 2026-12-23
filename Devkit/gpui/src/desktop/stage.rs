use super::{glass::Glass, media, text};
use gpui::{
    Background, BorderStyle, Bounds, BoxShadow, ContentMask, Corners, CursorStyle, Edges, FillOptions,
    FillRule, Hsla, LineCap, LineJoin, Path, PathBuilder, PathStyle, Pixels, StrokeOptions, Window,
    linear_color_stop, linear_gradient, point, px, quad, rgba, size,
};
use safer_ffi::prelude::*;
use std::{
    cell::RefCell,
    hash::{DefaultHasher, Hash, Hasher},
    mem::take,
    rc::Rc,
};
use text::finite;

const MAX_ITEMS: usize = 200_000;
const PATH_CACHE_ENTRIES: usize = 256;
const PATH_CACHE_STEPS: usize = 12;

type Stop = (f32, Hsla);

#[derive(Clone, PartialEq)]
enum Fill {
    Solid(Hsla),
    Gradient(f32, Vec<Stop>),
}

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Move(f32, f32),
    Line(f32, f32),
    Cubic([f32; 6]),
    Close,
}

#[derive(PartialEq)]
enum Shape {
    Quad(Bounds<Pixels>, Corners<Pixels>, Fill, Edges<Pixels>, Hsla),
    Shadow(Bounds<Pixels>, Corners<Pixels>, BoxShadow),
    Path(Outline, Fill),
    Text(u32, u32, f32, f32, f32, f32, Option<Hsla>),
    Image(media::Draw),
    Glass(Glass),
}

#[derive(Clone)]
struct Outline {
    path: Path,
    key: u64,
}

#[derive(Clone, Copy, PartialEq, Hash)]
enum PathStyleKey {
    Fill(bool),
    Stroke { width: u32, cap: u32, join: u32 },
}

struct CachedPath {
    style: PathStyleKey,
    steps: Vec<Step>,
    outline: Outline,
}

impl PartialEq for Outline {
    fn eq(&self, other: &Self) -> bool {
        self.key == other.key
    }
}

#[derive(PartialEq)]
struct Item {
    clip: Bounds<Pixels>,
    shape: Shape,
}

#[derive(Default)]
struct Stage {
    items: Vec<Item>,
    clips: Vec<Bounds<Pixels>>,
    stops: Vec<Stop>,
    angle: f32,
    steps: Vec<Step>,
    dash: Vec<Pixels>,
    paths: Vec<Option<CachedPath>>,
    cursor: u32,
}

#[derive(Clone, Default, PartialEq)]
pub struct Scene {
    items: Rc<Vec<Item>>,
    cursor: u32,
}

thread_local! {
    static STAGE: RefCell<Stage> = RefCell::default();
}

pub fn begin(viewport: Bounds<Pixels>) {
    STAGE.with_borrow_mut(|s| {
        s.items.clear();
        s.clips.clear();
        s.clips.push(viewport);
        s.stops.clear();
        s.angle = 0.;
        s.steps.clear();
        s.dash.clear();
        s.cursor = 0;
    });
}

pub fn end() -> Scene {
    STAGE.with_borrow_mut(|s| Scene { items: Rc::new(take(&mut s.items)), cursor: s.cursor })
}

pub fn reset() {
    STAGE.with_borrow_mut(|s| *s = Stage::default());
}

impl Scene {
    pub fn len(&self) -> u32 {
        self.items.len() as u32
    }
}

pub fn rect(x: f32, y: f32, w: f32, h: f32) -> Bounds<Pixels> {
    Bounds::new(point(px(finite(x)), px(finite(y))), size(px(finite(w).max(0.)), px(finite(h).max(0.))))
}

pub fn corners(a: f32, b: f32, c: f32, d: f32) -> Corners<Pixels> {
    let r = |v| px(finite(v).max(0.));
    Corners { top_left: r(a), top_right: r(b), bottom_right: r(c), bottom_left: r(d) }
}

impl Stage {
    fn push(&mut self, bounds: Option<Bounds<Pixels>>, shape: Shape) {
        let Some(&clip) = self.clips.last() else { return };
        if self.items.len() >= MAX_ITEMS || clip.is_empty() || bounds.is_some_and(|b| !b.intersects(&clip)) {
            return;
        }
        self.items.push(Item { clip, shape });
    }

    fn fill(&mut self, color: u32) -> Fill {
        let stops = take(&mut self.stops);
        match stops.len() {
            0 => Fill::Solid(rgba(color).into()),
            1 => Fill::Solid(stops[0].1),
            _ => Fill::Gradient(self.angle, stops),
        }
    }
}

fn two(angle: f32, a: Stop, b: Stop) -> Background {
    linear_gradient(angle, linear_color_stop(a.1, a.0), linear_color_stop(b.1, b.0))
}

fn layers(
    quad: Option<(Bounds<Pixels>, Corners<Pixels>)>,
    angle: f32,
    stops: &[Stop],
) -> Vec<(Option<Bounds<Pixels>>, Stop, Stop)> {
    let many = stops.len() > 2;
    let opaque = many && stops.iter().all(|stop| stop.1.a >= 1.);
    let angle_from_x_axis = angle % 360. - 90.;
    let axis_aligned = angle_from_x_axis % 90. == 0.;
    if many
        && let Some((bounds, radii)) = quad
        && (axis_aligned || !opaque || radii != Corners::default())
        && strip(bounds, angle, 0., 1.).is_some()
    {
        let last = stops.len() - 2;
        let pairs = stops.windows(2).enumerate();
        return pairs
            .filter_map(|(i, pair)| {
                let from = if i == 0 { 0. } else { pair[0].0 };
                let to = if i == last { 1. } else { pair[1].0 };
                Some((Some(strip(bounds, angle, from, to)?), pair[0], pair[1]))
            })
            .collect();
    }
    if opaque {
        let pairs = stops.windows(2).enumerate();
        return pairs
            .map(|(i, pair)| {
                let from = if i == 0 { pair[0].1 } else { Hsla { a: 0., ..pair[1].1 } };
                (None, (pair[0].0, from), pair[1])
            })
            .collect();
    }
    vec![(None, stops[0], stops[stops.len() - 1])]
}

impl Fill {
    fn paint(
        &self,
        window: &mut Window,
        quad: Option<(Bounds<Pixels>, Corners<Pixels>)>,
        draw: impl Fn(&mut Window, Background, bool),
    ) {
        match self {
            Fill::Solid(color) => draw(window, (*color).into(), true),
            Fill::Gradient(angle, stops) => {
                let layers = layers(quad, *angle, stops);
                let count = layers.len();
                for (i, (mask, from, to)) in layers.into_iter().enumerate() {
                    let background = two(*angle, from, to);
                    match mask {
                        Some(bounds) => window.with_content_mask(Some(ContentMask { bounds }), |window| {
                            draw(window, background, true);
                        }),
                        None => draw(window, background, i + 1 == count),
                    }
                }
            }
        }
    }
}

fn strip(bounds: Bounds<Pixels>, angle: f32, from: f32, to: f32) -> Option<Bounds<Pixels>> {
    let (from, to) = (from.clamp(0., 1.), to.clamp(0., 1.));
    let (o, s) = (bounds.origin, bounds.size);
    let vertical = |a: f32, b: f32| Bounds::new(point(o.x, o.y + s.height * a), size(s.width, s.height * (b - a)));
    let across = |a: f32, b: f32| Bounds::new(point(o.x + s.width * a, o.y), size(s.width * (b - a), s.height));
    match angle.rem_euclid(360.).round() as i32 % 360 {
        0 => Some(vertical(1. - to, 1. - from)),
        90 => Some(across(from, to)),
        180 => Some(vertical(from, to)),
        270 => Some(across(1. - to, 1. - from)),
        _ => None,
    }
}

impl Item {
    fn covers(&self, background: &Item) -> bool {
        let Shape::Quad(base, _, Fill::Solid(_), _, _) = &background.shape else { return false };
        let Shape::Quad(bounds, radii, Fill::Solid(color), edges, _) = &self.shape else { return false };
        color.a == 1. && self.clip == background.clip && bounds == base
            && *radii == Corners::default() && *edges == Edges::default()
    }
}

impl Scene {
    pub fn paint(&self, window: &mut Window) {
        window.set_window_cursor_style(match self.cursor {
            1 => CursorStyle::PointingHand,
            2 => CursorStyle::IBeam,
            3 => CursorStyle::ResizeLeftRight,
            4 => CursorStyle::ResizeUpDown,
            _ => CursorStyle::Arrow,
        });
        let items = match self.items.as_slice() {
            [background, next, ..] if next.covers(background) => &self.items[1..],
            items => items,
        };
        for item in items {
            window.with_content_mask(Some(ContentMask { bounds: item.clip }), |window| item.shape.paint(window));
        }
    }
}

impl Shape {
    fn paint(&self, window: &mut Window) {
        match self {
            Shape::Quad(bounds, radii, fill, edges, border) => {
                let bounds = &keep_thin(*bounds, window.scale_factor());
                let radii = radii.clamp_radii_for_quad_size(bounds.size);
                fill.paint(
                    window,
                    Some((*bounds, radii)),
                    |window, background, bordered| {
                        let edges = if bordered { *edges } else { Edges::default() };
                        window.paint_quad(quad(
                            *bounds,
                            radii,
                            background,
                            edges,
                            *border,
                            BorderStyle::Solid,
                        ));
                    },
                );
            }
            Shape::Shadow(bounds, radii, shadow) => {
                let radii = radii.clamp_radii_for_quad_size(bounds.size);
                if shadow.inset {
                    window.paint_inset_shadows(*bounds, radii, std::slice::from_ref(shadow));
                } else {
                    window.paint_drop_shadows(*bounds, radii, std::slice::from_ref(shadow));
                }
            }
            Shape::Path(outline, fill) => {
                fill.paint(window, None, |window, background, _| window.paint_path(outline.path.clone(), background));
            }
            Shape::Text(id, line, x, baseline, scale, opacity, ink) => {
                if let Some(block) = text::block(*id) {
                    block.paint(*line as usize, *x, *baseline, *scale, *opacity, *ink, window);
                }
            }
            Shape::Image(draw) => draw.paint(window),
            Shape::Glass(glass) => window.paint_backdrop_effect(glass.effect.clone()),
        }
    }
}

fn snapped(edge: Pixels, scale: f32) -> f32 {
    let edge = f32::from(edge) * scale;
    (edge.abs() - 0.5).ceil().copysign(edge)
}

fn keep_thin(bounds: Bounds<Pixels>, scale: f32) -> Bounds<Pixels> {
    let axis = |start: Pixels, length: Pixels| {
        let thin = (0.49..1.).contains(&(f32::from(length) * scale));
        if !thin || snapped(start, scale) != snapped(start + length, scale) {
            return (start, length);
        }
        (px((f32::from(start) * scale).floor() / scale), px(1. / scale))
    };
    let (x, width) = axis(bounds.origin.x, bounds.size.width);
    let (y, height) = axis(bounds.origin.y, bounds.size.height);
    Bounds::new(point(x, y), size(width, height))
}

fn stage<T>(f: impl FnOnce(&mut Stage) -> T) -> T {
    STAGE.with_borrow_mut(f)
}

pub fn image(draw: media::Draw) {
    stage(|s| s.push(Some(draw.bounds), Shape::Image(draw)));
}

pub fn glass(glass: Glass) {
    stage(|s| s.push(None, Shape::Glass(glass)));
}

#[ffi_export]
pub fn loom_clip_push(x: f32, y: f32, w: f32, h: f32) {
    stage(|s| {
        let clip = rect(x, y, w, h);
        let clip = s.clips.last().map_or(clip, |c| c.intersect(&clip));
        s.clips.push(clip);
    });
}

#[ffi_export]
pub fn loom_clip_pop() {
    stage(|s| {
        if s.clips.len() > 1 {
            s.clips.pop();
        }
    });
}

#[ffi_export]
pub fn loom_gradient(angle: f32) {
    stage(|s| {
        s.angle = finite(angle);
        s.stops.clear();
    });
}

#[ffi_export]
pub fn loom_gradient_stop(at: f32, color: u32) {
    stage(|s| {
        if s.stops.len() < 256 {
            s.stops.push((finite(at), rgba(color).into()));
        }
    });
}

#[ffi_export]
pub fn loom_quad(x: f32, y: f32, w: f32, h: f32, a: f32, b: f32, c: f32, d: f32, color: u32, border: f32, border_color: u32) {
    stage(|s| {
        let bounds = rect(x, y, w, h);
        let fill = s.fill(color);
        let edges = Edges::all(px(finite(border).max(0.)));
        s.push(Some(bounds), Shape::Quad(bounds, corners(a, b, c, d), fill, edges, rgba(border_color).into()));
    });
}

#[ffi_export]
pub fn loom_shadow(x: f32, y: f32, w: f32, h: f32, radius: f32, dx: f32, dy: f32, blur: f32, spread: f32, inset: bool, color: u32) {
    let shadow = BoxShadow {
        color: rgba(color).into(),
        offset: point(px(finite(dx)), px(finite(dy))),
        blur_radius: px(finite(blur).max(0.)),
        spread_radius: px(finite(spread)),
        inset,
    };
    stage(|s| s.push(None, Shape::Shadow(rect(x, y, w, h), corners(radius, radius, radius, radius), shadow)));
}

#[ffi_export]
pub fn loom_path_begin() {
    stage(|s| {
        s.steps.clear();
        s.dash.clear();
    });
}

fn step(step: Step) {
    stage(|s| {
        if s.steps.len() < 1 << 20 {
            s.steps.push(step);
        }
    });
}

#[ffi_export]
pub fn loom_path_move(x: f32, y: f32) {
    step(Step::Move(finite(x), finite(y)));
}

#[ffi_export]
pub fn loom_path_line(x: f32, y: f32) {
    step(Step::Line(finite(x), finite(y)));
}

#[ffi_export]
pub fn loom_path_cubic(ax: f32, ay: f32, bx: f32, by: f32, x: f32, y: f32) {
    step(Step::Cubic([ax, ay, bx, by, x, y].map(finite)));
}

#[ffi_export]
pub fn loom_path_close() {
    step(Step::Close);
}

#[ffi_export]
pub fn loom_path_dash(length: f32) {
    stage(|s| {
        if s.dash.len() < 32 {
            s.dash.push(px(finite(length).max(0.01)));
        }
    });
}

fn build(s: &mut Stage, style: PathStyleKey, builder: impl FnOnce(&[Pixels]) -> PathBuilder) -> Option<Outline> {
    if s.steps.is_empty() {
        return None;
    }
    let mut key = DefaultHasher::new();
    style.hash(&mut key);
    if let PathStyleKey::Stroke { .. } = style {
        for dash in &s.dash {
            f32::from(*dash).to_bits().hash(&mut key);
        }
    }
    for step in &s.steps {
        let (kind, values) = match *step {
            Step::Move(x, y) => (0u8, [x, y, 0., 0., 0., 0.]),
            Step::Line(x, y) => (1, [x, y, 0., 0., 0., 0.]),
            Step::Cubic(values) => (2, values),
            Step::Close => (3, [0.; 6]),
        };
        (kind, values.map(f32::to_bits)).hash(&mut key);
    }
    let key = key.finish();
    let slot = (s.dash.is_empty() && s.steps.len() <= PATH_CACHE_STEPS)
        .then_some(key as usize % PATH_CACHE_ENTRIES);
    if let Some(cached) = slot.and_then(|i| s.paths.get(i)).and_then(Option::as_ref)
        && cached.outline.key == key && cached.style == style && cached.steps == s.steps
    {
        return Some(cached.outline.clone());
    }
    let mut path = builder(&s.dash);
    let at = |x: f32, y: f32| point(px(x), px(y));
    let mut open = false;
    for step in &s.steps {
        match *step {
            Step::Move(x, y) => {
                path.move_to(at(x, y));
                open = true;
            }
            _ if !open => return None,
            Step::Line(x, y) => path.line_to(at(x, y)),
            Step::Cubic([ax, ay, bx, by, x, y]) => path.cubic_bezier_to(at(x, y), at(ax, ay), at(bx, by)),
            Step::Close => path.close(),
        }
    }
    let path = open.then(|| path.build().ok()).flatten()?;
    let outline = Outline { path, key };
    if let Some(slot) = slot {
        if s.paths.is_empty() {
            s.paths.resize_with(PATH_CACHE_ENTRIES, || None);
        }
        s.paths[slot] = Some(CachedPath { style, steps: s.steps.clone(), outline: outline.clone() });
    }
    Some(outline)
}

#[ffi_export]
pub fn loom_path_fill(color: u32, even_odd: bool) {
    stage(|s| {
        let fill_rule = if even_odd { FillRule::EvenOdd } else { FillRule::NonZero };
        let path = build(s, PathStyleKey::Fill(even_odd), |_| {
            PathBuilder::fill().with_style(PathStyle::Fill(FillOptions { fill_rule }))
        });
        let fill = s.fill(color);
        if let Some(path) = path {
            s.push(None, Shape::Path(path, fill));
        }
    });
}

#[ffi_export]
pub fn loom_path_stroke(color: u32, width: f32, cap: u32, join: u32) {
    stage(|s| {
        let options = StrokeOptions {
            line_width: finite(width).max(0.),
            line_cap: [LineCap::Butt, LineCap::Round, LineCap::Square][cap.min(2) as usize],
            line_join: [LineJoin::Miter, LineJoin::Round, LineJoin::Bevel][join.min(2) as usize],
            ..Default::default()
        };
        let style = PathStyleKey::Stroke { width: options.line_width.to_bits(), cap, join };
        let path = (options.line_width > 0.).then(|| build(s, style, |dash| {
            let builder = PathBuilder::stroke(px(options.line_width)).with_style(PathStyle::Stroke(options));
            if dash.is_empty() { builder } else { builder.dash_array(dash) }
        })).flatten();
        let fill = s.fill(color);
        if let Some(path) = path {
            s.push(None, Shape::Path(path, fill));
        }
    });
}

#[ffi_export]
pub fn loom_text_paint(id: u32, line: u32, x: f32, baseline: f32, scale: f32, opacity: f32, tinted: bool, color: u32) {
    let ink = tinted.then(|| rgba(color).into());
    stage(|s| s.push(None, Shape::Text(id, line, finite(x), finite(baseline), finite(scale), finite(opacity), ink)));
}

#[ffi_export]
pub fn loom_cursor(kind: u32) {
    stage(|s| s.cursor = kind);
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCALES: [f32; 8] = [1., 1.1, 1.25, 4. / 3., 1.5, 1.75, 1.8, 2.];

    #[test]
    fn reuses_paths_only_with_the_same_geometry_and_style() {
        let mut stage = Stage {
            steps: vec![Step::Move(0., 0.), Step::Line(4., 0.), Step::Line(4., 4.), Step::Close],
            ..Stage::default()
        };
        let fill = PathStyleKey::Fill(false);
        assert!(build(&mut stage, fill, |_| PathBuilder::fill()).is_some());
        assert!(build(&mut stage, fill, |_| panic!("identical path was built twice")).is_some());

        let mut rebuilt = 0;
        let mut fill_builder = |_: &[Pixels]| {
            rebuilt += 1;
            PathBuilder::fill()
        };
        assert!(build(&mut stage, PathStyleKey::Fill(true), &mut fill_builder).is_some());
        stage.steps[1] = Step::Line(5., 0.);
        assert!(build(&mut stage, fill, &mut fill_builder).is_some());
        assert_eq!(rebuilt, 2);
    }

    #[test]
    fn half_point_lines_cover_one_pixel() {
        for scale in SCALES {
            for step in 0..16_000 {
                let at = step as f32 * 0.25;
                let line = keep_thin(rect(at, at, 100., 0.5), scale);
                assert_eq!(snapped(line.bottom(), scale) - snapped(line.top(), scale), 1., "at {at}, scale {scale}");
                assert_eq!((line.left(), line.right()), (px(at), px(at + 100.)));
                assert!((f32::from(line.top()) - at).abs() * scale < 1.01, "moved from {at} at scale {scale}");
            }
        }
    }

    #[test]
    fn a_divider_stays_above_the_background_of_the_next_row() {
        for scale in SCALES {
            for row in 1..4_000 {
                let next = px(row as f32);
                let line = keep_thin(rect(0., row as f32 - 0.5, 100., 0.5), scale);
                assert!(snapped(line.top(), scale) < snapped(next, scale), "covered at {row}, scale {scale}");
            }
        }
    }

    #[test]
    fn an_angle_just_below_zero_splits_colors_like_zero() {
        let bounds = rect(10., 20., 100., 40.);
        for (from, to) in [(0., 0.5), (0.5, 1.)] {
            assert_eq!(
                strip(bounds, -4.2632564e-14, from, to),
                strip(bounds, 0., from, to)
            );
        }
    }

    #[test]
    fn other_rectangles_stay_where_they_are() {
        for (width, height) in [(100., 40.), (100., 0.), (100., 0.1), (0., 0.), (1., 1.)] {
            let bounds = rect(10.3, 20.7, width, height);
            assert_eq!(keep_thin(bounds, 1.25), bounds);
        }
    }

    #[test]
    fn every_stop_of_a_gradient_without_an_axis_aligned_split_is_painted() {
        let stops: Vec<Stop> = [0xff0000ff_u32, 0xffff00ff, 0x0000ffff]
            .into_iter()
            .zip([0., 0.5, 1.])
            .map(|(color, at)| (at, rgba(color).into()))
            .collect();
        for (quad, angle) in [
            (
                Some((rect(0., 0., 200., 200.), Corners::all(px(20.)))),
                135.,
            ),
            (None, 135.),
            (Some((rect(0., 0., 1000., 10.), Corners::default())), -0.49),
            (Some((rect(0., 0., 10., 1000.), Corners::default())), 89.51),
        ] {
            let painted = layers(quad, angle, &stops);
            let clear = Hsla { a: 0., ..stops[2].1 };
            assert_eq!(
                painted,
                [(None, stops[0], stops[1]), (None, (0.5, clear), stops[2])],
                "angle {angle}"
            );
        }
    }

    #[test]
    fn axis_aligned_rounded_and_translucent_gradients_keep_their_masks() {
        let bounds = rect(0., 0., 1000., 10.);
        let stops = [
            (0., rgba(0xff0000ff).into()),
            (0.5, rgba(0xffff00ff).into()),
            (1., rgba(0x0000ffff).into()),
        ];
        let mut translucent = stops;
        translucent[1].1 = rgba(0xffff0080).into();
        for (angle, radii, stops) in [
            (0., Corners::default(), stops),
            (-4.2632564e-14, Corners::default(), stops),
            (-0.49, Corners::default(), translucent),
            (-0.49, corners(5., 0., 0., 0.), stops),
        ] {
            assert_eq!(
                layers(Some((bounds, radii)), angle, &stops),
                [
                    (Some(rect(0., 5., 1000., 5.)), stops[0], stops[1]),
                    (Some(rect(0., 0., 1000., 5.)), stops[1], stops[2]),
                ],
                "angle {angle}, radii {radii:?}"
            );
        }
        assert_eq!(
            layers(Some((bounds, Corners::default())), -0.49, &stops[..2]),
            [(None, stops[0], stops[1])]
        );
    }
}
