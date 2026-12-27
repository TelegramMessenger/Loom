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
        if let Some(advance) = span.attachment {
            utf16 += part.encode_utf16().count() as u32;
            while ends.peek().is_some_and(|&n| n < utf16) {
                ends.next();
            }
            if !part.is_empty() {
                result.push(Cluster {
                    end: span.bytes.start + span.bytes.count,
                    advance: f64::from(advance) + f64::from(span.gap),
                    hard: false,
                    whitespace: false,
                    blank: false,
                    tab: false,
                    allowed: ends.peek() == Some(&utf16),
                });
            }
            continue;
        }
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
                advance: f64::from(c.advance)
                    + if offset == part.len() {
                        f64::from(span.gap)
                    } else {
                        0.
                    },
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

fn advance(x: f64, cluster: &Cluster) -> f64 {
    let start = if cluster.tab {
        x.max(((x / 28.).floor() + 1.).min(12.) * 28.)
    } else {
        x
    };
    start + cluster.advance
}

fn next(cs: &[Cluster], start: usize, width: f64) -> usize {
    let mut x = 0.0_f64;
    let mut last_break = start;
    let mut hanging = false;
    for (i, c) in cs.iter().enumerate().skip(start) {
        if c.hard {
            return i + 1;
        }
        x = advance(x, c);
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
) -> Result<(Vec<Row>, u32), Error> {
    let cs = clusters(cache, text, spans)?;
    let byte = |i: usize| if i == 0 { 0 } else { cs[i - 1].end };
    let width = if cut == Cut::Balance && limit == usize::MAX {
        balanced(&cs, width)
    } else {
        width
    };
    let mut rows = Vec::new();
    let mut token_color = spans.first().map_or(face.color, |span| span.face.color);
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
                let mut fitted = cs[start].end;
                let mut x = 0.0;
                for cluster in &cs[start..] {
                    if cluster.hard {
                        break;
                    }
                    x = advance(x, cluster);
                    if x > width {
                        break;
                    }
                    fitted = cluster.end;
                }
                if let Some(span) = spans.iter().find(|span| {
                    span.bytes.start < fitted && fitted <= span.bytes.start + span.bytes.count
                }) {
                    token_color = span.face.color;
                }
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
    Ok((rows, token_color))
}

pub(super) fn shape(
    cache: &mut Paragraphs,
    request: &loom_render::page_text::TextRequest<'_>,
    output: &mut loom_render::page_text::TextOutput<'_>,
    theme: &mut loom_render::runtime::Theme,
    search: Option<&loom_render::search_field::SearchField>,
    scale: f64,
    mut resolve: impl FnMut(&mut loom_render::page_images::PageImages) -> Result<(), Error>,
    missing: impl FnMut(&str, &str) -> Result<(), Error>,
) -> Result<resources::ShapedText, Error> {
    use super::{desktop_text, face};
    use loom_render::text::{FirstLineIndent, LineGrid, Value};
    let font = face(request)?;
    let bytes = TableRange {
        start: 0,
        count: request.text.len().try_into().map_err(|_| Error::Limit)?,
    };
    let mut inline = Vec::new();
    let mut highlights = Vec::new();
    let mut spoilers = Vec::new();
    let mut spans = desktop_text::spans(
        request,
        font,
        bytes,
        theme,
        &mut inline,
        &mut highlights,
        &mut spoilers,
        missing,
    )?;
    let mut marks = Vec::new();
    if !inline.is_empty() {
        let (indices, requests): (Vec<_>, Vec<_>) = inline
            .into_iter()
            .map(|item| ((item.span, item.emoji), item.request))
            .unzip();
        let assets = loom_render::page_images::PageImages::resolve_inline(requests, &mut resolve)?;
        if assets.len() != indices.len() {
            return Err(Error::Index);
        }
        for ((index, emoji), asset) in indices.into_iter().zip(assets) {
            let span = &mut spans[index];
            let piece = std::str::from_utf8(
                span.bytes
                    .slice(request.text.as_bytes())
                    .ok_or(Error::Index)?,
            )
            .map_err(|_| Error::Index)?;
            let mut natural = || -> Result<f32, Error> {
                Ok(cache
                    .clusters(piece, span.face, span.kern, true)?
                    .iter()
                    .map(|c| c.advance)
                    .sum())
            };
            let width = match &asset {
                Some(asset) if !emoji => asset.size.width as f32,
                _ => natural()?,
            };
            span.attachment = Some(width);
            if let Some(asset) = asset {
                marks.push(loom_render::inline::Mark {
                    bytes: span.bytes,
                    image: Some(asset.handle),
                    height: (!emoji).then_some(asset.size.height),
                    tint: asset.tint,
                    emoji,
                    shown: if span.face.color & 255 == 0 { 0. } else { 1. },
                });
            }
        }
    }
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
    let (rows, token_color) = rows(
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
    let block = resources::ShapedText::prepare(
        &request.text,
        Face {
            color: token_color,
            ..font
        },
        &spans,
        &rows,
    )?;
    let mut widths = Vec::new();
    let measured = block.layout(
        &mut widths,
        request.inner.width,
        grid,
        FirstLineIndent::new(0., request.inner.width, false),
        false,
    )?;
    if !marks.is_empty() || !highlights.is_empty() || !spoilers.is_empty() {
        let mut bands = Vec::new();
        measured.bands(
            measured.origin(request),
            request.alignment,
            request.natural,
            &mut bands,
        )?;
        super::desktop_highlights::paint(
            &highlights,
            block.handle(),
            &rows,
            &spans,
            &bands,
            fixed,
            measured.origin(request)[0],
            output,
        )?;
        super::desktop_highlights::spoilers(
            &spoilers,
            block.handle(),
            &rows,
            &spans,
            &bands,
            fixed.unwrap_or(height),
            output,
        )?;
        let mut pictures = Vec::new();
        block.inline_pictures(&marks, &bands, &mut pictures)?;
        for picture in pictures {
            output.attachment(picture)?;
        }
    }
    if let Some(search) = search {
        let assets = loom_render::page_images::PageImages::resolve_inline(search.requests(request), resolve)?;
        let size = measured.answer(true).size;
        let origin = search.paint([size.width, size.height], scale, &assets, output)?;
        measured.paint_at(origin, loom_render::runtime::Align::Start, false, output)?;
    } else {
        measured.paint(request, output)?;
    }
    Ok(block)
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;

    #[test]
    fn truncated_line_uses_the_ink_at_the_last_fitting_cluster() {
        crate::desktop::text::tests::install_bundled();
        let font = Face {
            family: ".SystemUIFont",
            size: 14.,
            weight: 400.,
            flags: 0,
            color: 0x000000ff,
        };
        let source = "A longer green label across the page";
        let span = Span {
            bytes: range(0, 2),
            face: font,
            gap: 0.,
            kern: 0.,
            attachment: None,
        };
        let colored = Span {
            bytes: range(2, source.len() as u32),
            face: Face {
                color: 0x11aa00ff,
                ..font
            },
            ..span
        };
        let mut cache = Paragraphs::default();
        for cut in [Cut::End, Cut::Middle, Cut::Start] {
            let (plan, ink) =
                rows(&mut cache, source, &[span, colored], font, 90., 1, cut).unwrap();
            assert!(plan[0].cut.is_some());
            assert_eq!(ink, colored.face.color);
        }
    }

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
        let (plan, _) = rows(&mut cache, text, &spans, face, 500., 10, Cut::End).unwrap();
        let pieces: Vec<_> = plan
            .iter()
            .map(|r| std::str::from_utf8(r.bytes.slice(text.as_bytes()).unwrap()).unwrap())
            .collect();
        assert_eq!(pieces, ["אב", "", "abcdef xyz"]);
        for cut in [Cut::End, Cut::Start, Cut::Middle, Cut::Clip] {
            let (plan, _) = rows(&mut cache, text, &spans, face, 36., 1, cut).unwrap();
            assert_eq!(plan.len(), 1);
            assert_eq!(plan[0].cut.is_some(), cut != Cut::Clip);
            if let Some(hidden) = plan[0].cut {
                assert!(std::str::from_utf8(hidden.slice(text.as_bytes()).unwrap()).is_ok());
            }
        }
    }
}
