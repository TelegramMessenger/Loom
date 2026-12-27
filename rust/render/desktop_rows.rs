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
) -> Result<(Vec<Row>, u32, Option<f64>), Error> {
    let cs = clusters(cache, text, spans)?;
    let byte = |i: usize| if i == 0 { 0 } else { cs[i - 1].end };
    let width = if cut == Cut::Balance && limit == usize::MAX {
        balanced(&cs, width)
    } else {
        width
    };
    let mut rows = Vec::new();
    let mut cut_width = None;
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
                let prefix = cs[start..head].iter().fold(0., advance);
                cut_width = Some(cs[tail..stop].iter().fold(prefix + token, advance));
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
    Ok((rows, token_color, cut_width))
}

pub(super) struct Laid<'a> {
    pub block: resources::ShapedText,
    pub rows: Vec<Row>,
    pub grid: loom_render::text::LineGrid,
    fixed: Option<f64>,
    spans: Vec<Span<'a>>,
    marks: Vec<loom_render::inline::Mark>,
    highlights: Vec<super::desktop_highlights::Highlight>,
    spoilers: Vec<TableRange>,
    quote: Option<super::desktop_quotes::Layout>,
    cut_width: Option<f64>,
    height: f64,
    descent: f64,
}

impl Laid<'_> {
    pub fn measured<'a>(
        &'a self,
        widths: &'a mut Vec<loom_render::text::MeasuredLine>,
        width: f64,
    ) -> Result<resources::Measured<'a>, Error> {
        let mut measured = self.block.layout(
            widths,
            width,
            self.grid,
            loom_render::text::FirstLineIndent::new(0., width, false),
            false,
        )?;
        if let Some(quote) = &self.quote {
            measured.size = quote.size;
        } else if let Some(mut ink) = self.cut_width {
            for index in 0..self.rows.len().saturating_sub(1) {
                ink = ink.max(self.block.measured_line(index as u32, false)?.width);
            }
            measured.size.width = ink.min(width).ceil();
        }
        Ok(measured)
    }
}

pub(super) fn lay<'a>(
    cache: &mut Paragraphs,
    request: &loom_render::page_text::TextRequest<'a>,
    theme: &mut loom_render::runtime::Theme,
    field_lines: Option<loom_render::page_text::FieldLines>,
    resolve: impl FnOnce(&mut loom_render::page_images::PageImages) -> Result<(), Error>,
    missing: impl FnMut(&str, &str) -> Result<(), Error>,
) -> Result<Laid<'a>, Error> {
    use super::{desktop_text, face};
    use loom_render::text::{LineGrid, Value};
    let font = face(request)?;
    let bytes = TableRange {
        start: 0,
        count: request.text.len().try_into().map_err(|_| Error::Limit)?,
    };
    let mut inline = Vec::new();
    let mut highlights = Vec::new();
    let mut spoilers = Vec::new();
    let mut quote = None;
    let mut spans = desktop_text::spans(
        request,
        font,
        bytes,
        theme,
        &mut inline,
        &mut highlights,
        &mut spoilers,
        &mut quote,
        missing,
    )?;
    if let Some(dots) = field_lines.and_then(|field| field.dots(font.size.into(), font.weight.into())) {
        for span in &mut spans {
            span.kern = dots.kern as f32;
        }
    }
    let mut marks = Vec::new();
    if !inline.is_empty() {
        let (indices, requests): (Vec<_>, Vec<_>) = inline
            .into_iter()
            .map(|item| ((item.span, item.emoji), item.request))
            .unzip();
        let assets = loom_render::page_images::PageImages::resolve_inline(requests, resolve)?;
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
    let fixed = request
        .font
        .line_height
        .map(|height| height.points(f64::from(font.size)));
    for p in request.properties.iter().filter(|p| p.action.is_none()) {
        let n = request
            .values
            .double(p.value)
            .filter(|x| x.is_finite() && *x > 0.);
        match p.key {
            27 => limit = n.unwrap_or(0.) as usize,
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
    if let Some(field) = field_lines {
        limit = field.limit();
        cut = if field.wraps() { Cut::End } else { Cut::Clip };
    }
    let (rows, token_color, cut_width) = rows(
        cache,
        &request.text,
        &spans,
        font,
        field_lines.map_or_else(
            || (request.inner.width - quote.as_ref().map_or(0., |q| q.inset())).max(0.),
            |lines| lines.width(request.inner.width),
        ),
        limit,
        cut,
    )?;
    let metrics = font.metrics()?;
    let ascent = f64::from(metrics.ascent);
    let descent = f64::from(metrics.descent);
    let height = (ascent + descent).floor();
    let grid = if field_lines.is_some_and(|lines| lines.text_field()) {
        loom_render::page_text::FieldLines::grid(ascent, descent)
    } else {
        fixed.map_or_else(
            || LineGrid::new(height, (height * 0.12).floor(), 0.),
            |h| LineGrid::fixed_height(ascent, descent, h),
        )
    };
    let block = resources::ShapedText::prepare(
        &request.text,
        Face {
            color: token_color,
            ..font
        },
        &spans,
        &rows,
    )?;
    let line_height = fixed.unwrap_or(height);
    let quote = quote
        .map(|q| q.layout(&block, font, line_height, grid.advance() - line_height))
        .transpose()?;
    Ok(Laid {
        cut_width,
        block,
        rows,
        grid,
        fixed,
        spans,
        marks,
        highlights,
        spoilers,
        quote,
        height,
        descent,
    })
}

pub(super) fn shape(
    cache: &mut Paragraphs,
    headers: &mut Vec<resources::ShapedText>,
    request: &loom_render::page_text::TextRequest<'_>,
    output: &mut loom_render::page_text::TextOutput<'_>,
    theme: &mut loom_render::runtime::Theme,
    field_lines: Option<loom_render::page_text::FieldLines>,
    search: Option<&loom_render::search_field::SearchField>,
    scale: f64,
    mut resolve: impl FnMut(&mut loom_render::page_images::PageImages) -> Result<(), Error>,
    missing: impl FnMut(&str, &str) -> Result<(), Error>,
) -> Result<resources::ShapedText, Error> {
    let laid = lay(cache, request, theme, field_lines, &mut resolve, missing)?;
    let mut widths = Vec::new();
    let measured = laid.measured(&mut widths, request.inner.width)?;
    let Laid {
        block,
        rows,
        fixed,
        spans,
        marks,
        highlights,
        spoilers,
        quote,
        height,
        descent,
        ..
    } = &laid;
    let mut bands = if let Some(quote) = quote {
        quote.place(request, block, output)?
    } else {
        Vec::new()
    };
    if !marks.is_empty() || !highlights.is_empty() || !spoilers.is_empty() {
        if quote.is_none() {
            measured.bands(
                measured.origin(request),
                request.alignment,
                request.natural,
                &mut bands,
            )?;
        }
        super::desktop_highlights::paint(
            highlights,
            block.handle(),
            rows,
            spans,
            &bands,
            *fixed,
            measured.origin(request)[0],
            output,
        )?;
        super::desktop_highlights::spoilers(
            spoilers,
            block.handle(),
            rows,
            spans,
            &bands,
            fixed.unwrap_or(*height),
            output,
        )?;
        let mut pictures = Vec::new();
        block.inline_pictures(marks, &bands, &mut pictures)?;
        for picture in pictures {
            output.attachment(picture)?;
        }
    }
    if let Some(search) = search {
        let assets = loom_render::page_images::PageImages::resolve_inline(
            search.requests(request),
            resolve,
        )?;
        let size = measured.answer(true).size;
        let origin = search.paint([size.width, size.height], scale, &assets, output)?;
        measured.paint_at(origin, loom_render::runtime::Align::Start, false, output)?;
    } else if let Some(field) = field_lines.filter(|lines| lines.text_field()) {
        let mut origin = measured.origin(request);
        let alignment = if field.single_line() {
            if request.alignment == loom_render::runtime::Align::End {
                origin[0] = (origin[0] - 1.).max(request.inner.x);
            }
            loom_render::runtime::Align::Start
        } else {
            request.alignment
        };
        origin[1] = field.top(request.inner, measured.answer(true).size.height, *descent);
        if let Some(font) = spans.first().map(|span| span.face)
            && let Some(dots) = field.dots(font.size.into(), font.weight.into())
        {
            let radius = dots.diameter / 2.;
            let id = block.handle();
            for (line, row) in rows.iter().enumerate() {
                let y = origin[1] + laid.grid.baseline(line) - dots.rise - radius;
                let x = |byte| f64::from(crate::desktop::text::loom_text_x(id, line as u32, byte));
                for byte in (0..row.bytes.count).step_by("•".len()) {
                    let left = origin[0] + (x(byte) + x(byte + "•".len() as u32)) / 2. - radius;
                    if left >= request.inner.x + request.inner.width {
                        break;
                    }
                    output.background(loom_render::page_text::TextBackground {
                        frame: loom_render::Frame {
                            x: left, y, width: dots.diameter, height: dots.diameter,
                        },
                        radius: radius as f32,
                        color: font.color,
                    })?;
                }
            }
        } else if field.editing() {
            let directions = loom_render::page_text::FieldLines::paragraph_directions(
                &request.text, rows.iter().map(|row| row.bytes.start),
            );
            let size = measured.answer(true).size;
            for (line, rtl) in directions.enumerate() {
                let width = block.measured_line(line as u32, rtl)?.width;
                let left = if rtl || request.alignment == loom_render::runtime::Align::End {
                    request.inner.x + (request.inner.width - width).max(0.)
                } else if request.alignment == loom_render::runtime::Align::Center {
                    origin[0] + (size.width - width).max(0.) / 2.
                } else {
                    request.inner.x
                };
                output.line(loom_render::list::TextLine::placed(
                    block.handle(),
                    loom_render::text::PlacedLine { line, x: 0., baseline: laid.grid.baseline(line) },
                    [left, origin[1]],
                )?)?;
            }
        } else {
            measured.paint_at(origin, alignment, false, output)?;
        }
    } else if quote.is_none() {
        measured.paint(request, output)?;
    }
    if let Some(header) = laid.quote.and_then(|quote| quote.header) {
        headers.push(header);
    }
    Ok(laid.block)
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
            let (plan, ink, width) =
                rows(&mut cache, source, &[span, colored], font, 90., 1, cut).unwrap();
            assert!(plan[0].cut.is_some());
            assert_eq!(ink, colored.face.color);
            let hidden = plan[0].cut.unwrap();
            let mark = cache
                .clusters("…", font, 0., true)
                .unwrap()
                .iter()
                .map(|cluster| f64::from(cluster.advance))
                .sum::<f64>();
            let mut from = 0;
            let mut visible = mark;
            for cluster in clusters(&mut cache, source, &[span, colored]).unwrap() {
                if cluster.end <= hidden.start || from >= hidden.start + hidden.count {
                    visible += cluster.advance;
                }
                from = cluster.end;
            }
            assert_eq!(width, Some(visible));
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
        let (plan, _, _) = rows(&mut cache, text, &spans, face, 500., 10, Cut::End).unwrap();
        let pieces: Vec<_> = plan
            .iter()
            .map(|r| std::str::from_utf8(r.bytes.slice(text.as_bytes()).unwrap()).unwrap())
            .collect();
        assert_eq!(pieces, ["אב", "", "abcdef xyz"]);
        for cut in [Cut::End, Cut::Start, Cut::Middle, Cut::Clip] {
            let (plan, _, _) = rows(&mut cache, text, &spans, face, 36., 1, cut).unwrap();
            assert_eq!(plan.len(), 1);
            assert_eq!(plan[0].cut.is_some(), cut != Cut::Clip);
            if let Some(hidden) = plan[0].cut {
                assert!(std::str::from_utf8(hidden.slice(text.as_bytes()).unwrap()).is_ok());
            }
        }
    }
}
