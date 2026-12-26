use super::{carry, panes, window, wm};
use gpui::{
    App, BorderStyle, Bounds, CursorStyle, Decorations, Hitbox, HitboxBehavior, Hsla, MouseButton, PathBuilder, Pixels, Point, ResizeEdge, Rgba, SharedString,
    TextAlign, TextRun, Tiling, TruncateFrom, Window, WindowButton, WindowButtonLayout, fill, font, outline, point, px, rgba, size,
};
use safer_ffi::prelude::*;
use std::cell::{Cell, RefCell};

const BAR: f32 = 36.;
const GRIP: f32 = 5.;
const CORNER: f32 = 14.;
const BUTTON: f32 = 24.;
const STEP: f32 = 36.;
const MARGIN: f32 = 6.;
const DRAG: f32 = 4.;
const TITLE: f32 = 14.;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shape {
    tiling: Tiling,
    maximized: bool,
    bare: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Part {
    Edge(ResizeEdge),
    Button(WindowButton),
    Bar,
}

#[derive(Default)]
pub struct Kept {
    shape: Option<Shape>,
    title: SharedString,
    color: u32,
    hover: Option<Part>,
    held: Option<(Part, Point<Pixels>)>,
}

thread_local! {
    static SHAPE: Cell<Option<Shape>> = const { Cell::new(None) };
    static ASKED: Cell<bool> = const { Cell::new(false) };
    static TITLE_TEXT: RefCell<SharedString> = RefCell::default();
    static COLOR: Cell<u32> = const { Cell::new(0) };
    static HOVER: Cell<Option<Part>> = const { Cell::new(None) };
    static HELD: Cell<Option<(Part, Point<Pixels>)>> = const { Cell::new(None) };
}

pub fn swap(kept: &mut Kept) {
    kept.shape = SHAPE.replace(kept.shape);
    TITLE_TEXT.with_borrow_mut(|title| std::mem::swap(title, &mut kept.title));
    kept.color = COLOR.replace(kept.color);
    kept.hover = HOVER.replace(kept.hover);
    kept.held = HELD.replace(kept.held);
}

fn shape(decorations: Decorations, maximized: bool, fullscreen: bool, bare: bool) -> Option<Shape> {
    match decorations {
        _ if fullscreen => None,
        Decorations::Client { tiling } => Some(Shape { tiling, maximized, bare }),
        Decorations::Server => bare.then_some(Shape { tiling: Tiling::default(), maximized, bare }),
    }
}

pub fn begin(window: &Window) {
    let bare = cfg!(any(test, not(target_os = "macos"))) && wm::is_bare(panes::current());
    SHAPE.set(shape(window.window_decorations(), window.is_maximized(), window.is_fullscreen(), bare));
    ASKED.set(false);
}

#[ffi_export]
pub fn loom_host_frame_inset(title: char_p::Ref<'_>, color: u32) -> f32 {
    ASKED.set(true);
    TITLE_TEXT.with_borrow_mut(|shown| {
        if shown.as_ref() != title.to_str() {
            *shown = title.to_str().to_owned().into();
        }
    });
    COLOR.set(color);
    SHAPE.get().filter(|shape| !shape.bare).map_or(0., |_| BAR)
}

fn shown() -> Option<Shape> {
    SHAPE.get().filter(|shape| shape.bare || ASKED.get())
}

fn edge(position: Point<Pixels>, extent: gpui::Size<Pixels>, shape: Shape) -> Option<ResizeEdge> {
    if shape.maximized {
        return None;
    }
    let (x, y, width, height) = (f32::from(position.x), f32::from(position.y), f32::from(extent.width), f32::from(extent.height));
    let free = shape.tiling;
    let reach = |first: bool, second: bool| if first || second { CORNER } else { GRIP };
    let (at_left, at_right, at_top, at_bottom) = (x < GRIP, x >= width - GRIP, y < GRIP, y >= height - GRIP);
    let left = !free.left && x < reach(at_top, at_bottom);
    let right = !free.right && x >= width - reach(at_top, at_bottom);
    let top = !free.top && y < reach(at_left, at_right);
    let bottom = !free.bottom && y >= height - reach(at_left, at_right);
    match (left, right, top, bottom) {
        (true, _, true, _) => Some(ResizeEdge::TopLeft),
        (_, true, true, _) => Some(ResizeEdge::TopRight),
        (true, _, _, true) => Some(ResizeEdge::BottomLeft),
        (_, true, _, true) => Some(ResizeEdge::BottomRight),
        (true, ..) => Some(ResizeEdge::Left),
        (_, true, ..) => Some(ResizeEdge::Right),
        (_, _, true, _) => Some(ResizeEdge::Top),
        (.., true) => Some(ResizeEdge::Bottom),
        _ => None,
    }
}

fn buttons(width: Pixels, layout: WindowButtonLayout) -> impl Iterator<Item = (WindowButton, Bounds<Pixels>)> {
    let place = move |button, x: f32| (button, Bounds::new(point(px(x), px((BAR - BUTTON) / 2.)), size(px(BUTTON), px(BUTTON))));
    let right: Vec<_> = layout.right.into_iter().flatten().collect();
    let start = f32::from(width) - MARGIN - BUTTON - STEP * right.len().saturating_sub(1) as f32;
    let left = layout.left.into_iter().flatten().enumerate().map(move |(i, button)| place(button, MARGIN + STEP * i as f32));
    left.chain(right.into_iter().enumerate().map(move |(i, button)| place(button, start + STEP * i as f32)))
}

fn part(position: Point<Pixels>, extent: gpui::Size<Pixels>, shape: Shape, layout: WindowButtonLayout) -> Option<Part> {
    if shape.bare {
        return edge(position, extent, shape).map(Part::Edge);
    }
    if let Some((button, _)) = (position.y < px(BAR)).then(|| buttons(extent.width, layout).find(|(_, bounds)| bounds.contains(&position))).flatten() {
        return Some(Part::Button(button));
    }
    if let Some(edge) = edge(position, extent, shape) {
        return Some(Part::Edge(edge));
    }
    (position.y < px(BAR)).then_some(Part::Bar)
}

fn layout(cx: &App) -> WindowButtonLayout {
    cx.button_layout().unwrap_or(WindowButtonLayout { left: [None; 3], right: [Some(WindowButton::Close), None, None] })
}

fn found(position: Point<Pixels>, window: &Window, cx: &App) -> Option<Part> {
    part(position, window.viewport_size(), shown()?, layout(cx))
}

pub fn press(position: Point<Pixels>, button: MouseButton, clicks: usize, window: &mut Window, cx: &mut App) -> bool {
    let Some(part) = found(position, window, cx) else { return false };
    match (part, button) {
        (Part::Edge(edge), MouseButton::Left) => carry::resize(edge, window, cx),
        (Part::Bar, MouseButton::Left) if clicks == 2 => window.zoom_window(),
        (Part::Bar, MouseButton::Right) => window.show_window_menu(position),
        (Part::Bar | Part::Button(_), MouseButton::Left) => HELD.set(Some((part, position))),
        _ => {}
    }
    true
}

pub fn covers(position: Point<Pixels>, window: &Window, cx: &App) -> bool {
    found(position, window, cx).is_some()
}

pub fn moved(position: Point<Pixels>, held: bool, window: &mut Window, cx: &mut App) -> bool {
    if let Some((part, from)) = HELD.get() {
        if !held {
            HELD.set(None);
        } else if part == Part::Bar && (f32::from(position.x - from.x).abs() > DRAG || f32::from(position.y - from.y).abs() > DRAG) {
            HELD.set(None);
            window.start_window_move();
        }
    }
    let part = (!held || HELD.get().is_some()).then(|| found(position, window, cx)).flatten();
    if HOVER.replace(part) != part {
        window.refresh();
        if part.is_some() {
            window::left(window, cx);
        }
    }
    part.is_some() || HELD.get().is_some()
}

pub fn release(position: Point<Pixels>, window: &mut Window, cx: &App) -> bool {
    let Some((part, _)) = HELD.take() else { return false };
    if let Part::Button(button) = part
        && found(position, window, cx) == Some(part)
    {
        match button {
            WindowButton::Close => window::close(window),
            WindowButton::Minimize => window.minimize_window(),
            WindowButton::Maximize => window.zoom_window(),
        }
    }
    true
}

pub fn exited(window: &mut Window) {
    if HOVER.take().is_some() {
        window.refresh();
    }
}

fn cursor(edge: ResizeEdge) -> CursorStyle {
    match edge {
        ResizeEdge::Left | ResizeEdge::Right => CursorStyle::ResizeLeftRight,
        ResizeEdge::Top | ResizeEdge::Bottom => CursorStyle::ResizeUpDown,
        ResizeEdge::TopLeft | ResizeEdge::BottomRight => CursorStyle::ResizeUpLeftDownRight,
        ResizeEdge::TopRight | ResizeEdge::BottomLeft => CursorStyle::ResizeUpRightDownLeft,
    }
}

pub fn hitboxes(window: &mut Window, cx: &App) -> Vec<(Hitbox, CursorStyle)> {
    let Some(shape) = shown() else { return Vec::new() };
    let extent = window.viewport_size();
    let (width, height) = (f32::from(extent.width), f32::from(extent.height));
    let mut zones = Vec::new();
    if !shape.bare {
        zones.push((Bounds::new(point(px(0.), px(0.)), size(extent.width, px(BAR))), CursorStyle::Arrow));
    }
    let strips = [
        (0., CORNER, GRIP, height - 2. * CORNER),
        (width - GRIP, CORNER, GRIP, height - 2. * CORNER),
        (CORNER, 0., width - 2. * CORNER, GRIP),
        (CORNER, height - GRIP, width - 2. * CORNER, GRIP),
        (0., 0., CORNER, CORNER),
        (width - CORNER, 0., CORNER, CORNER),
        (0., height - CORNER, CORNER, CORNER),
        (width - CORNER, height - CORNER, CORNER, CORNER),
    ];
    for (x, y, w, h) in strips {
        let middle = point(px((x + w / 2.).clamp(0., (width - 1.).max(0.))), px((y + h / 2.).clamp(0., (height - 1.).max(0.))));
        if let Some(found) = edge(middle, extent, shape) {
            zones.push((Bounds::new(point(px(x), px(y)), size(px(w.max(0.)), px(h.max(0.)))), cursor(found)));
        }
    }
    if !shape.bare {
        zones.extend(buttons(extent.width, layout(cx)).map(|(_, bounds)| (bounds, CursorStyle::Arrow)));
    }
    zones.into_iter().map(|(bounds, style)| (window.insert_hitbox(bounds, HitboxBehavior::Normal), style)).collect()
}

fn ink(color: u32) -> (Hsla, Hsla) {
    let background = if color & 0xff == 0 { rgba(0xffffffff) } else { rgba(color | 0xff) };
    let Rgba { r, g, b, .. } = background;
    let text = if 0.299 * r + 0.587 * g + 0.114 * b > 0.5 { rgba(0x000000ff) } else { rgba(0xffffffff) };
    (background.into(), text.into())
}

pub fn paint(hitboxes: &[(Hitbox, CursorStyle)], window: &mut Window, cx: &mut App) {
    let Some(shape) = shown() else { return };
    for (hitbox, style) in hitboxes {
        window.set_cursor_style(*style, hitbox);
    }
    if shape.bare {
        return;
    }
    let extent = window.viewport_size();
    let (background, text) = ink(COLOR.get());
    let faint = text.opacity(0.14);
    window.paint_quad(fill(Bounds::new(point(px(0.), px(0.)), size(extent.width, px(BAR))), background));
    window.paint_quad(fill(Bounds::new(point(px(0.), px(BAR - 1.)), size(extent.width, px(1.))), faint));
    if !shape.maximized {
        window.paint_quad(outline(Bounds::new(point(px(0.), px(0.)), extent), faint, BorderStyle::Solid));
    }
    let ink = if window.is_window_active() { text } else { text.opacity(0.5) };
    let layout = layout(cx);
    let reserved = |side: [Option<WindowButton>; 3]| MARGIN + STEP * side.iter().flatten().count() as f32;
    let side = reserved(layout.left).max(reserved(layout.right));
    let title = TITLE_TEXT.with_borrow(Clone::clone);
    let room = px(f32::from(extent.width) - 2. * side);
    if !title.is_empty() && room >= px(2. * TITLE) {
        let mut face = font(".SystemUIFont");
        face.weight = gpui::FontWeight::BOLD;
        let run = TextRun { len: title.len(), font: face.clone(), color: ink, background_color: None, underline: None, strikethrough: None };
        let mut wrapper = window.text_system().line_wrapper(face, px(TITLE));
        let (title, runs) = wrapper.truncate_line(title, room, "\u{2026}", std::slice::from_ref(&run), TruncateFrom::End);
        let line = window.text_system().shape_line(title, px(TITLE), &runs, None);
        let origin = point((extent.width - line.width) / 2., px((BAR - 20.) / 2.));
        line.paint(origin, px(20.), TextAlign::Left, None, window, cx).ok();
    }
    let hover = HOVER.get();
    for (button, bounds) in buttons(extent.width, layout) {
        let strength = if hover == Some(Part::Button(button)) { 0.2 } else { 0.08 };
        window.paint_quad(fill(bounds, text.opacity(strength)).corner_radii(px(BUTTON / 2.)));
        let center = bounds.center();
        let at = |x: f32, y: f32| point(center.x + px(x), center.y + px(y));
        let mut path = PathBuilder::stroke(px(1.5));
        match button {
            WindowButton::Close => {
                path.move_to(at(-4., -4.));
                path.line_to(at(4., 4.));
                path.move_to(at(4., -4.));
                path.line_to(at(-4., 4.));
            }
            WindowButton::Minimize => {
                path.move_to(at(-4., 4.));
                path.line_to(at(4., 4.));
            }
            WindowButton::Maximize => {
                let half = if shape.maximized { 3. } else { 4. };
                path.move_to(at(-half, -half));
                path.line_to(at(half, -half));
                path.line_to(at(half, half));
                path.line_to(at(-half, half));
                path.line_to(at(-half, -half));
            }
        }
        if let Ok(path) = path.build() {
            window.paint_path(path, ink);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const EXTENT: gpui::Size<Pixels> = gpui::Size { width: px(900.), height: px(640.) };

    const EDGES: [(f32, f32, ResizeEdge); 8] = [
        (2., 300., ResizeEdge::Left),
        (897., 300., ResizeEdge::Right),
        (450., 2., ResizeEdge::Top),
        (450., 637., ResizeEdge::Bottom),
        (2., 2., ResizeEdge::TopLeft),
        (897., 8., ResizeEdge::TopRight),
        (8., 637., ResizeEdge::BottomLeft),
        (888., 637., ResizeEdge::BottomRight),
    ];

    fn free() -> Shape {
        Shape { tiling: Tiling::default(), maximized: false, bare: false }
    }

    fn close_only() -> WindowButtonLayout {
        WindowButtonLayout { left: [None; 3], right: [Some(WindowButton::Close), None, None] }
    }

    fn at(x: f32, y: f32, shape: Shape) -> Option<Part> {
        part(point(px(x), px(y)), EXTENT, shape, close_only())
    }

    #[test]
    fn only_a_window_that_draws_its_own_frame_has_a_bar_outside_full_screen() {
        let client = Decorations::Client { tiling: Tiling::default() };
        assert_eq!(shape(client, false, false, false), Some(free()));
        assert_eq!(shape(client, true, false, false), Some(Shape { maximized: true, ..free() }));
        assert_eq!(shape(client, false, true, false), None);
        assert_eq!(shape(Decorations::Server, false, false, false), None);
    }

    #[test]
    fn a_window_without_a_border_has_edges_and_no_bar_with_any_window_manager() {
        let bare = Shape { bare: true, ..free() };
        for decorations in [Decorations::Client { tiling: Tiling::default() }, Decorations::Server] {
            assert_eq!(shape(decorations, false, false, true), Some(bare));
            assert_eq!(shape(decorations, false, true, true), None);
        }
        for (x, y, edge) in EDGES {
            assert_eq!(at(x, y, bare), Some(Part::Edge(edge)), "{x} {y}");
        }
        for (x, y) in [(450., 20.), (882., 18.), (450., 300.)] {
            assert_eq!(at(x, y, bare), None, "{x} {y}");
        }
        SHAPE.set(Some(bare));
        assert_eq!(loom_host_frame_inset(char_p::new("Film").as_ref(), 0), 0.);
        SHAPE.set(None);
    }

    #[test]
    fn edges_and_corners_resize_and_the_rest_of_the_bar_moves() {
        for (x, y, edge) in EDGES {
            assert_eq!(at(x, y, free()), Some(Part::Edge(edge)), "{x} {y}");
        }
        assert_eq!(at(450., 20., free()), Some(Part::Bar));
        assert_eq!(at(450., 36., free()), None);
        assert_eq!(at(894., 300., free()), None);
    }

    #[test]
    fn a_maximized_window_keeps_its_bar_and_button_and_resizes_nowhere() {
        let shape = Shape { maximized: true, ..free() };
        assert_eq!(at(2., 2., shape), Some(Part::Bar));
        assert_eq!(at(2., 300., shape), None);
        assert_eq!(at(882., 18., shape), Some(Part::Button(WindowButton::Close)));
    }

    #[test]
    fn a_tiled_window_resizes_only_at_its_free_edges() {
        let shape = Shape { tiling: Tiling { top: true, left: true, bottom: true, right: false }, ..free() };
        assert_eq!(at(897., 300., shape), Some(Part::Edge(ResizeEdge::Right)));
        assert_eq!(at(897., 2., shape), Some(Part::Edge(ResizeEdge::Right)));
        assert_eq!(at(2., 300., shape), None);
        assert_eq!(at(450., 2., shape), Some(Part::Bar));
    }

    #[test]
    fn buttons_stand_on_the_sides_the_settings_name() {
        let layout = WindowButtonLayout {
            left: [Some(WindowButton::Close), None, None],
            right: [Some(WindowButton::Minimize), Some(WindowButton::Maximize), None],
        };
        let places: Vec<_> = buttons(px(900.), layout).map(|(button, bounds)| (button, f32::from(bounds.origin.x))).collect();
        assert_eq!(places, [(WindowButton::Close, 6.), (WindowButton::Minimize, 834.), (WindowButton::Maximize, 870.)]);
        let narrow: Vec<_> = buttons(px(100.), layout).map(|(_, bounds)| f32::from(bounds.right())).collect();
        assert_eq!(narrow, [30., 58., 94.]);
    }

    #[cfg(feature = "capture")]
    #[test]
    fn a_finger_on_the_frame_is_not_offered_to_the_screen() {
        use crate::desktop::{media, touch::loom_host_on_finger, window::screen_view};
        use gpui::{AppContext, PlatformInput, TestAppContext, TouchEvent, TouchPhase};
        thread_local! {
            static OFFERED: RefCell<Vec<f32>> = RefCell::default();
        }
        extern "C" fn offered(_: u32, _: f32, y: f32) -> bool {
            OFFERED.with_borrow_mut(|offered| offered.push(y));
            true
        }
        extern "C" fn nothing(_: u32, _: f32, _: f32) -> bool {
            false
        }
        let _guard = media::tests::exclusive();
        loom_host_on_finger(offered);
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| {
            window.draw(cx).clear(cx);
            SHAPE.set(Some(free()));
            ASKED.set(true);
            for (y, phase) in [(20., TouchPhase::Started), (20., TouchPhase::Ended), (100., TouchPhase::Started)] {
                let event = TouchEvent { phase, position: point(px(240.), px(y)), ..Default::default() };
                window.dispatch_event(PlatformInput::Touch(event), cx);
            }
        })
        .unwrap();
        loom_host_on_finger(nothing);
        SHAPE.set(None);
        ASKED.set(false);
        assert_eq!(OFFERED.take(), [100.]);
    }
}
