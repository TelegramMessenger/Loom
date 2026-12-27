use super::{Error, TableRange, resources};
use resources::{Face, Paragraphs, Row, Span};

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Cut {
    End,
    Middle,
    Start,
    Clip,
    Balance,
}

struct Cluster {
    end: u32,
    advance: f64,
    hard: bool,
    whitespace: bool,
    blank: bool,
    tab: bool,
    allowed: bool,
}

fn range(start: u32, end: u32) -> TableRange {
    TableRange {
        start,
        count: end - start,
    }
}

fn clusters(cache: &mut Paragraphs, text: &str, spans: &[Span<'_>]) -> Result<Vec<Cluster>, Error> {
    let mut breaks = Vec::new();
    resources::line_breaks(text, &mut breaks)?;
    let mut result = Vec::new();
    let mut ends = breaks.into_iter().peekable();
    let mut utf16 = 0;
    for span in spans {
        let part = span.bytes.slice(text.as_bytes()).ok_or(Error::Index)?;
        let part = std::str::from_utf8(part).map_err(|_| Error::Index)?;
        let shaped = cache.clusters(part, span.face, span.kern, true)?;
        let mut chars = part.char_indices();
        let mut offset = 0;
        for c in shaped.iter() {
            let start = offset;
            let mut units = 0;
            while units < c.length {
                let (byte, ch) = chars.next().ok_or(Error::Index)?;
                units += ch.len_utf16() as u32;
                offset = byte + ch.len_utf8();
            }
            if units != c.length || start == offset {
                return Err(Error::Index);
            }
            let piece = &part[start..offset];
            let whitespace = piece.chars().all(char::is_whitespace);
            utf16 += units;
            while ends.peek().is_some_and(|&n| n < utf16) {
                ends.next();
            }
            result.push(Cluster {
                end: span.bytes.start + offset as u32,
                advance: f64::from(c.advance),
                hard: piece.contains([
                    '\n', '\r', '\u{b}', '\u{c}', '\u{85}', '\u{2028}', '\u{2029}',
                ]),
                whitespace,
                blank: whitespace && !piece.contains(['\u{a0}', '\u{2007}', '\u{202f}']),
                tab: piece == "\t",
                allowed: ends.peek() == Some(&utf16),
            });
        }
        if offset != part.len() {
            return Err(Error::Resource);
        }
    }
    Ok(result)
}

fn next(cs: &[Cluster], start: usize, width: f64) -> usize {
    let mut x = 0.0_f64;
    let mut last_break = start;
    let mut hanging = false;
    for (i, c) in cs.iter().enumerate().skip(start) {
        if c.hard {
            return i + 1;
        }
        if c.tab {
            x = x.max(((x / 28.).floor() + 1.).min(12.) * 28.);
        }
        x += c.advance;
        if x > width {
            if hanging && (!c.whitespace || c.tab) {
                return i;
            }
            if !hanging && !c.blank {
                return if last_break > start {
                    last_break
                } else {
                    i.max(start + 1)
                };
            }
            hanging = true;
        }
        if c.allowed {
            last_break = i + 1;
        }
    }
    cs.len()
}

fn balanced(cs: &[Cluster], width: f64) -> f64 {
    let lines = |w, limit| {
        let (mut start, mut count) = (0, 0usize);
        while start < cs.len() && count <= limit {
            start = next(cs, start, w);
            count += 1;
        }
        count
    };
    let target = lines(width, usize::MAX);
    if target <= 1 || !width.is_finite() {
        return width;
    }
    let (mut low, mut high) = (1., width);
    while high - low > 1. {
        let mid = ((low + high) / 2.).floor();
        if mid <= low || mid >= high {
            break;
        }
        if lines(mid, target) > target {
            low = mid;
        } else {
            high = mid;
        }
    }
    high
}

pub(super) fn rows(
    cache: &mut Paragraphs,
    text: &str,
    spans: &[Span<'_>],
    face: Face<'_>,
    width: f64,
    limit: usize,
    cut: Cut,
) -> Result<Vec<Row>, Error> {
    let cs = clusters(cache, text, spans)?;
    let byte = |i: usize| if i == 0 { 0 } else { cs[i - 1].end };
    let width = if cut == Cut::Balance && limit == usize::MAX {
        balanced(&cs, width)
    } else {
        width
    };
    let mut rows = Vec::new();
    let mut start = 0;
    while start < cs.len() {
        let end = next(&cs, start, width);
        let mut last = byte(end);
        if text.as_bytes().get(last as usize - 1) == Some(&b'\n') {
            last -= 1;
        }
        let mut row = Row {
            bytes: range(byte(start), last),
            cut: None,
        };
        if rows.len() + 1 == limit && end < cs.len() && cut != Cut::Clip {
            let token: f64 = cache
                .clusters("…", face, 0., true)?
                .iter()
                .map(|c| f64::from(c.advance))
                .sum();
            let paragraph = if matches!(cut, Cut::End | Cut::Balance) {
                cs[start..]
                    .iter()
                    .position(|c| c.hard)
                    .map(|i| start + i)
                    .filter(|&i| i + 1 < cs.len())
            } else {
                None
            };
            if token <= width || paragraph.is_some() {
                let stop = paragraph.unwrap_or(cs.len());
                let room = (width - token) / if cut == Cut::Middle { 2. } else { 1. };
                let mut head = start;
                let mut tail = stop;
                let mut left = room;
                if cut != Cut::Start {
                    while head < stop && cs[head].advance <= left {
                        left -= cs[head].advance;
                        head += 1;
                    }
                    while head > start && cs[head - 1].whitespace {
                        head -= 1;
                    }
                }
                if matches!(cut, Cut::Middle | Cut::Start) {
                    left = room;
                    while tail > head && cs[tail - 1].advance <= left {
                        tail -= 1;
                        left -= cs[tail].advance;
                    }
                    while tail < stop && cs[tail].whitespace {
                        tail += 1;
                    }
                }
                row = Row {
                    bytes: range(byte(start), byte(stop)),
                    cut: Some(range(byte(head), byte(tail))),
                };
            }
        }
        rows.push(row);
        if rows.len() == limit {
            break;
        }
        start = end;
    }
    Ok(rows)
}

pub(super) fn shape(
    cache: &mut Paragraphs,
    request: &loom_render::page_text::TextRequest<'_>,
    output: &mut loom_render::page_text::TextOutput<'_>,
    theme: &mut loom_render::runtime::Theme,
    missing: impl FnMut(&str, &str) -> Result<(), Error>,
) -> Result<resources::ShapedText, Error> {
    use super::{desktop_text, face};
    use loom_render::text::{FirstLineIndent, LineGrid, Value};
    let font = face(request)?;
    let bytes = TableRange {
        start: 0,
        count: request.text.len().try_into().map_err(|_| Error::Limit)?,
    };
    let spans = desktop_text::spans(request, font, bytes, theme, missing)?;
    let mut limit = 0;
    let mut cut = Cut::End;
    let mut fixed = None;
    for p in request.properties.iter().filter(|p| p.action.is_none()) {
        let n = request
            .values
            .double(p.value)
            .filter(|x| x.is_finite() && *x > 0.);
        match p.key {
            27 => limit = n.unwrap_or(0.) as usize,
            107 => {
                fixed =
                    n.map(|x| (x * 1000.).round().clamp(1., 32767.) / 1000. * f64::from(font.size))
            }
            108 => fixed = n.map(|x| (x * 16.).round().clamp(1., 32767.) / 16.),
            139 => {
                if let Value::String(id) = p.value {
                    cut = match request.values.string(id).map_err(|_| Error::Index)? {
                        "middle" => Cut::Middle,
                        "head" | "start" => Cut::Start,
                        "clip" => Cut::Clip,
                        "balance" => Cut::Balance,
                        _ => Cut::End,
                    }
                }
            }
            _ => {}
        }
    }
    if limit == 0 {
        limit = if matches!(cut, Cut::Middle | Cut::Start) {
            1
        } else {
            usize::MAX
        };
    }
    let rows = rows(
        cache,
        &request.text,
        &spans,
        font,
        request.inner.width,
        limit,
        cut,
    )?;
    let metrics = font.metrics()?;
    let ascent = f64::from(metrics.ascent);
    let descent = f64::from(metrics.descent);
    let height = (ascent + descent).floor();
    let grid = fixed.map_or_else(
        || LineGrid::new(height, (height * 0.12).floor(), 0.),
        |h| LineGrid::fixed_height(ascent, descent, h),
    );
    let block = resources::ShapedText::prepare(&request.text, font, &spans, &rows)?;
    let mut widths = Vec::new();
    block
        .layout(
            &mut widths,
            request.inner.width,
            grid,
            FirstLineIndent::new(0., request.inner.width, false),
            false,
        )?
        .paint(request, output)?;
    Ok(block)
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;

    #[test]
    fn rtl_newlines_and_cut_positions_use_utf8_boundaries() {
        crate::desktop::text::tests::install_bundled();
        let face = Face {
            family: ".SystemUIFont",
            size: 14.,
            weight: 400.,
            flags: 0,
            color: 0xffffffff,
        };
        let text = "אב\n\nabcdef xyz";
        let spans = [Span {
            bytes: range(0, text.len() as u32),
            face,
            gap: 0.,
            kern: 0.,
            attachment: None,
        }];
        let mut cache = Paragraphs::default();
        let plan = rows(&mut cache, text, &spans, face, 500., 10, Cut::End).unwrap();
        let pieces: Vec<_> = plan
            .iter()
            .map(|r| std::str::from_utf8(r.bytes.slice(text.as_bytes()).unwrap()).unwrap())
            .collect();
        assert_eq!(pieces, ["אב", "", "abcdef xyz"]);
        for cut in [Cut::End, Cut::Start, Cut::Middle, Cut::Clip] {
            let plan = rows(&mut cache, text, &spans, face, 36., 1, cut).unwrap();
            assert_eq!(plan.len(), 1);
            assert_eq!(plan[0].cut.is_some(), cut != Cut::Clip);
            if let Some(hidden) = plan[0].cut {
                assert!(std::str::from_utf8(hidden.slice(text.as_bytes()).unwrap()).is_ok());
            }
        }
    }
}
