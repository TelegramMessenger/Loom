use crate::scroll::ControlRect;
use loom_render::{Frame, selection_shape};

pub fn unit(clicks: isize, whole: bool) -> u8 {
    if clicks < 2 {
        0
    } else if clicks == 3 {
        2
    } else if whole {
        3
    } else {
        1
    }
}

pub fn pressed(x: f64, y: f64, px: f64, py: f64) -> bool {
    (x.ceil() - px.ceil()).abs() <= 1. && (y.ceil() - py.round()).abs() <= 1.
}

pub fn origin(
    content: ControlRect,
    width: f64,
    height: f64,
    center: bool,
    end: bool,
) -> ControlRect {
    let free = content.width - width;
    let dx = if center {
        (free / 2.).round()
    } else if end {
        free
    } else {
        0.
    };
    ControlRect {
        x: content.x + dx.max(0.),
        y: content.y + ((content.height - height) / 2.).round().max(0.),
        width,
        height,
    }
}

pub fn supports(code: u8, pager: bool, width: f64, height: f64) -> bool {
    use loom_runtime::layout::tree::Kind::{self, *};
    match Kind::from_code(code) {
        Some(
            List | HList | Group | Bind | Conditional | ForEach | VStack | HStack | ZStack | Spacer
            | Rect | Circle | Divider | Text | Button | Svg | Slider | RadialProgress,
        ) => true,
        Some(HScroll) => !pager,
        Some(Image | Media) => width.is_finite() && height.is_finite(),
        _ => false,
    }
}

#[repr(C)]
#[derive(Default)]
pub struct SelectionPress {
    clear: bool,
    enabled: bool,
    respond: bool,
    anchor: bool,
    whole: bool,
    words: bool,
    multiple: bool,
    extend: bool,
}

pub fn selection(
    clicks: isize,
    shift: bool,
    native: bool,
    disabled: bool,
    whole: bool,
) -> SelectionPress {
    SelectionPress {
        clear: !shift,
        enabled: !native || !disabled,
        respond: !native || !shift,
        anchor: !shift,
        whole: clicks == 2 && whole,
        words: clicks == 2,
        multiple: clicks >= 2,
        extend: shift && clicks == 1,
    }
}

pub fn select_piece(
    selected: (isize, isize),
    line: isize,
    range: (isize, isize),
    anchor: (isize, isize),
    cursor: (isize, isize),
) -> Option<(isize, isize)> {
    let (first, last) = if cursor.0 < anchor.0 {
        (cursor, anchor)
    } else {
        (anchor, cursor)
    };
    let start = if line == first.0 { first.1 } else { range.0 };
    let end = if line == last.0 { last.1 } else { range.1 };
    if start == end {
        return Some(selected);
    }
    let total = selected
        .1
        .checked_sub(selected.0)?
        .checked_add(end.max(start).checked_sub(end.min(start))?)?;
    let lower = selected.0.min(start.min(end));
    Some((lower, lower.checked_add(total)?))
}

#[cfg(test)]
mod selection_tests {
    use super::*;
    #[test]
    fn backwards_multi_line_drag_counts_only_shown_characters() {
        let empty = (isize::MAX, isize::MAX);
        let first = select_piece(empty, 1, (6, 10), (1, 9), (0, 2)).unwrap();
        assert_eq!(first, (6, 9));
        assert_eq!(select_piece(first, 0, (0, 5), (1, 9), (0, 2)), Some((2, 8)));
        assert_eq!(select_piece(empty, 0, (0, 5), (0, 2), (0, 2)), Some(empty));
        assert_eq!(select_piece(empty, 0, (0, 5), (0, 4), (0, 1)), Some((1, 4)));
    }
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Mark {
    pub(crate) rect: ControlRect,
    pub(crate) radius: f64,
    pub(crate) kind: u64,
}
fn shaped(rects: &[ControlRect], shape: impl FnOnce(&[Frame]) -> Vec<selection_shape::Mark>) -> Vec<Mark> {
    let rects: Vec<Frame> = rects.iter().map(|&r| r.into()).collect();
    shape(&rects)
        .into_iter()
        .map(|m| Mark { rect: m.rect.into(), radius: m.radius, kind: m.kind })
        .collect()
}
pub fn marks(kind: u8, rects: &[ControlRect], a: f64, b: f64) -> Vec<Mark> {
    match kind {
        0 => shaped(rects, |rects| selection_shape::groups(rects, a)),
        1 => shaped(rects, selection_shape::outline),
        2 => shaped(rects, |rects| selection_shape::segments(rects, a, b)),
        3 => block_corners(rects, a, b),
        _ => Vec::new(),
    }
}
pub fn selection_band(baseline: f64, height: f64, descent: f64, leading: f64) -> ControlRect {
    let (y, height) = selection_shape::band(baseline, height, descent - leading);
    ControlRect { y, height, ..ControlRect::default() }
}

use loom_runtime::controls::shown_text;
pub fn set_selection(
    element: bool,
    permitted: bool,
    start: isize,
    length: isize,
    limit: isize,
) -> u8 {
    if !element {
        return 1;
    }
    if !permitted {
        return 0;
    }
    if start == isize::MAX {
        return 1;
    }
    if shown_text::holds(start, length, limit) {
        2
    } else {
        0
    }
}
pub fn menu_kind(text: bool, hidden: bool, local: bool, parent: bool, selectable: bool) -> u8 {
    if !text || hidden {
        0
    } else if local || parent {
        1
    } else if selectable {
        2
    } else {
        0
    }
}
#[repr(C)]
#[derive(Default)]
pub struct CopyPlan {
    source: u8,
    all: bool,
    attributed: bool,
}
pub fn copy_plan(
    anywhere: bool,
    start: isize,
    length: isize,
    limit: isize,
    link: bool,
    header: bool,
    selection: bool,
    native: bool,
) -> CopyPlan {
    let source = if length > 0 && shown_text::holds(start, length, limit) {
        1
    } else if link {
        2
    } else if anywhere {
        3
    } else {
        0
    };
    CopyPlan {
        source,
        all: !selection && !header,
        attributed: !native && !header,
    }
}
#[cfg(test)]
mod copy_tests {
    use super::*;
    #[test]
    fn selection_precedes_a_link_and_a_word() {
        let plan = |start, link| copy_plan(true, start, 2, 4, link, false, false, false);
        assert_eq!(plan(1, true).source, 1);
        assert_eq!(plan(3, true).source, 2);
        assert_eq!(plan(isize::MAX, false).source, 3);
        let no = copy_plan(false, 0, 0, 4, false, true, false, false);
        assert!(!no.attributed && !no.all && no.source == 0);
        assert_eq!(set_selection(true, false, 0, 4, 4), 0);
        assert_eq!(set_selection(false, false, 0, 4, 4), 1);
        assert_eq!(set_selection(true, true, 3, 2, 4), 0);
        assert_eq!(set_selection(true, true, 0, 4, 4), 2);
    }
}

#[repr(C)]
#[derive(Default)]
pub struct Release {
    pub multiple: bool,
    pub compare: bool,
    pub extend: bool,
    pub seek: bool,
    pub handled: bool,
}
pub fn release(
    clicks: isize,
    shift: bool,
    native: bool,
    anchored: bool,
    pressed: bool,
    same: bool,
    length: isize,
    selected: bool,
) -> Release {
    let press = selection(clicks, shift, native, false, false);
    Release {
        multiple: press.multiple,
        compare: press.words && pressed && same && length > 0,
        extend: press.extend && selected,
        seek: native && !anchored,
        handled: selected || anchored,
    }
}
pub fn copy_source(hosted: bool, paragraph: bool, original: bool, matching: bool) -> u8 {
    if original && matching {
        1
    } else if hosted && paragraph {
        2
    } else {
        0
    }
}
pub fn copy_links(library: bool, markdown: bool) -> u8 {
    if library {
        1
    } else if markdown {
        2
    } else {
        0
    }
}
pub fn menu_passive(text: bool, selectable: bool, disabled: bool, direct: bool) -> bool {
    text && !selectable && !disabled && direct
}
#[cfg(test)]
mod copying_tests {
    use super::*;
    #[test]
    fn original_formatting_requires_the_exact_displayed_text() {
        assert_eq!(copy_source(true, true, true, true), 1);
        assert_eq!(copy_source(true, true, true, false), 2);
        assert_eq!(copy_source(false, true, true, false), 0);
        assert_eq!(copy_links(false, true), 2);
        assert_eq!(copy_links(true, true), 1);
    }
    #[test]
    fn release_distinguishes_dragged_words_from_extension() {
        let words = release(2, false, true, true, true, true, 4, true);
        assert!(words.compare && words.handled && !words.extend);
        let shift = release(1, true, true, false, false, true, 2, true);
        assert!(shift.extend && shift.seek && !shift.compare);
        assert!(!release(1, true, false, false, false, false, 0, false).handled);
    }
}

pub fn copier(after: u8, rich: bool, plain: bool) -> u8 {
    if after == 0 && rich {
        1
    } else if after <= 1 && plain {
        2
    } else {
        0
    }
}

#[test]
fn copying_tries_the_rich_handler_before_plain_text_and_then_the_host() {
    assert_eq!(copier(0, true, true), 1);
    assert_eq!(copier(0, false, true), 2);
    assert_eq!(copier(1, true, true), 2);
    assert_eq!(copier(1, true, false), 0);
    assert_eq!(copier(2, true, true), 0);
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Line {
    rect: ControlRect,
    flush: f64,
}

pub fn line_rects(
    lines: &[Line],
    out: &mut [ControlRect],
    width: f64,
    join: f64,
    side: f64,
    top: f64,
    bottom: f64,
) {
    let mut order: Vec<_> = (0..lines.len()).collect();
    order.sort_by(|&i, &j| lines[j].rect.width.total_cmp(&lines[i].rect.width));
    for (r, line) in out.iter_mut().zip(lines) {
        *r = line.rect;
    }
    for i in order {
        let span = out[i].width;
        for j in [i.wrapping_sub(1), i + 1] {
            if let Some(r) = out.get_mut(j)
                && span > r.width
                && span - r.width < join
            {
                r.width = span;
            }
        }
    }
    for (r, line) in out.iter_mut().zip(lines) {
        if line.flush == 0.5 {
            r.x = ((width - r.width) / 2.).floor();
            r.width += 4. * side;
        } else {
            r.x = if line.flush == 1. {
                width - r.width
            } else {
                r.x
            } - side;
            r.width += 2. * side;
        }
        r.y -= top;
        r.height = r.height + top + bottom;
    }
}

fn block_corners(rects: &[ControlRect], outer: f64, inner: f64) -> Vec<Mark> {
    let mut result = Vec::new();
    for (i, r) in rects.iter().enumerate() {
        let before = rects.get(i.wrapping_sub(1));
        let after = rects.get(i + 1);
        let gap = match (before, after) {
            (Some(a), Some(b)) => inner.min(((b.y - (a.y + a.height)) / 2.).floor()),
            _ => inner,
        };
        for corner in 0..4 {
            let left = corner % 2 == 0;
            let top = corner < 2;
            let x = if left { r.x } else { r.x + r.width };
            let y = if top { r.y } else { r.y + r.height };
            let dx = if left { 1. } else { -1. };
            let dy = if top { 1. } else { -1. };
            let adjacent = if top { before } else { after };
            let probe = if left { x } else { x - 1. };
            let (inside, point_y, center_x, center_y) = if let Some(n) = adjacent
                .filter(|n| probe >= n.x && probe < n.x + n.width && y >= n.y && y < n.y + n.height)
            {
                let difference = if left && top {
                    r.x - n.x
                } else {
                    r.x + r.width - (n.x + n.width)
                };
                if difference.abs() < inner || gap <= 0. {
                    continue;
                }
                let y = if top { n.y + n.height } else { n.y };
                (true, y, x - dx * gap, y + dy * gap)
            } else if outer > 0. {
                (false, y, x + dx * outer, y + dy * outer)
            } else {
                continue;
            };
            result.push(Mark {
                rect: ControlRect {
                    x,
                    y: point_y,
                    width: center_x,
                    height: center_y,
                },
                radius: (center_x - x).abs(),
                kind: (i as u64) << 3
                    | u64::from(left)
                    | u64::from(top) << 1
                    | u64::from(inside) << 2,
            });
        }
    }
    result
}

#[test]
fn adjoining_selection_lines_share_width_before_alignment_and_padding() {
    let line = |width, flush| Line {
        rect: ControlRect {
            x: 2.,
            y: 4.,
            width,
            height: 13.,
        },
        flush,
    };
    let mut out = [ControlRect::default(); 3];
    line_rects(
        &[line(20., 0.), line(18., 0.5), line(9., 1.)],
        &mut out,
        41.,
        4.,
        1.,
        2.,
        3.,
    );
    assert_eq!(
        out.map(|r| (r.x, r.y, r.width, r.height)),
        [(1., 2., 22., 18.), (10., 2., 24., 18.), (31., 2., 11., 18.)]
    );
}

#[test]
fn selection_lines_of_nearly_equal_width_join_and_padding_widens_a_centered_line() {
    let line = |x, y, width, flush| Line { rect: ControlRect { x, y, width, height: 10. }, flush };
    let mut joined = [ControlRect::default(); 2];
    line_rects(&[line(0., 0., 50., 0.), line(0., 12., 46., 0.)], &mut joined, 100., 10., 0., 0., 0.);
    assert_eq!(joined.map(|r| r.width), [50., 50.]);
    let mut centered = [ControlRect::default()];
    line_rects(&[line(20., 3., 40., 0.5)], &mut centered, 100., 10., 5., 2., 1.);
    assert_eq!(centered.map(|r| [r.x, r.y, r.width, r.height]), [[30., 1., 60., 13.]]);
}

#[test]
fn selection_block_uses_neighbor_for_the_inside_turn() {
    let rows = [
        ControlRect {
            x: 0.,
            y: 0.,
            width: 80.,
            height: 20.,
        },
        ControlRect {
            x: 10.,
            y: 16.,
            width: 50.,
            height: 20.,
        },
    ];
    let marks = block_corners(&rows, 8., 4.);
    let left = marks.iter().find(|m| m.kind == 15).unwrap();
    assert_eq!(
        (left.rect.x, left.rect.y, left.rect.width, left.rect.height),
        (10., 20., 6., 24.)
    );
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct SelectionContext {
    pub enabled: bool,
    pub reset: bool,
    pub inactive: bool,
    pub use_host: bool,
}

pub fn selection_context(
    permission: i8,
    key: i8,
    hosted: bool,
    selected: bool,
) -> SelectionContext {
    SelectionContext {
        enabled: permission != 0,
        reset: selected && permission == 0,
        inactive: key == 0,
        use_host: hosted,
    }
}

#[test]
fn selection_uses_the_window_and_keeps_an_absent_permission_provider_enabled() {
    let active = selection_context(-1, -1, false, true);
    assert!(active.enabled && !active.inactive && !active.reset && !active.use_host);
    let hidden = selection_context(0, 0, true, true);
    assert!(!hidden.enabled && hidden.inactive && hidden.reset && hidden.use_host);
    assert!(!selection_context(0, 1, false, false).reset);
}

#[cfg(test)]
mod supported_kind_tests {
    use super::*;
    #[test]
    fn supports_kind_handles_scroll_media_and_unsupported_kinds() {
        assert!(supports(13, false, f64::NAN, f64::NAN));
        assert!(supports(33, true, f64::NAN, f64::NAN));
        assert!(supports(30, false, f64::NAN, f64::NAN));
        assert!(!supports(30, true, f64::NAN, f64::NAN));
        assert!(supports(4, false, 120., 80.));
        assert!(!supports(4, false, f64::NAN, 80.));
        assert!(!supports(23, false, f64::INFINITY, 80.));
        assert!(!supports(23, false, 40., f64::NAN));
        assert!(!supports(12, false, f64::NAN, f64::NAN));
        assert!(!supports(8, false, f64::NAN, f64::NAN));
    }
}
