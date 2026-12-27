#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes, find, keep};
use loom_text_tools::{
    Mark, MarkdownSearch, Template, each_mark_with_edges, each_run, parse_marked,
};
use std::ops::Range;
use std::sync::Mutex;

fn text(input: &[u8]) -> Option<&str> {
    u32::try_from(input.len()).ok()?;
    str::from_utf8(input).ok()
}

struct Output<'a>(&'a mut [u8]);

impl Output<'_> {
    const MARK_BYTES: usize = 5 * size_of::<u32>();

    fn number(&mut self, value: usize) {
        self.put(&(value as u32).to_le_bytes());
    }

    fn range(&mut self, range: Range<usize>) {
        self.number(range.start);
        self.number(range.len());
    }

    fn string(&mut self, text: &str) {
        self.number(text.len());
        self.put(text.as_bytes());
    }

    fn mark(&mut self, mark: Mark) {
        let (place, rest) = std::mem::take(&mut self.0).split_at_mut(Self::MARK_BYTES);
        let fields = place.as_chunks_mut::<4>().0;
        for (field, value) in fields.iter_mut().zip([
            mark.open,
            mark.close,
            mark.target.start,
            mark.target.len(),
            mark.end,
        ]) {
            *field = (value as u32).to_le_bytes();
        }
        self.0 = rest;
    }

    fn put(&mut self, bytes: &[u8]) {
        let (place, rest) = std::mem::take(&mut self.0).split_at_mut(bytes.len());
        place.copy_from_slice(bytes);
        self.0 = rest;
    }
}

fn search(options: u64) -> MarkdownSearch {
    if options & 2 != 0 {
        MarkdownSearch::Unicode17
    } else if options & 4 != 0 {
        MarkdownSearch::Unicode15
    } else {
        MarkdownSearch::Unicode16
    }
}

pub(crate) fn parse(options: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(text) = text(input) else {
        return false;
    };
    let parsed = parse_marked(text, options & 1 != 0, search(options));
    if output.len()
        < 12 + parsed.text.len()
            + 8 * parsed.bold.len()
            + 12 * parsed.links.len()
            + parsed
                .links
                .iter()
                .map(|link| link.target.len())
                .sum::<usize>()
    {
        return false;
    }
    let mut out = Output(output);
    out.string(&parsed.text);
    out.number(parsed.bold.len());
    for range in parsed.bold {
        out.range(range);
    }
    out.number(parsed.links.len());
    for link in parsed.links {
        out.range(link.range);
        out.string(&link.target);
    }
    true
}

pub(crate) fn runs(keep_brackets: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(text) = text(input) else {
        return false;
    };
    if output.len() < 3 * text.len() + 6 {
        return false;
    }
    let mut out = Output(output);
    each_run(text, keep_brackets != 0, |text, target| {
        out.put(&[if target.is_some() { 2 } else { 1 }]);
        out.string(text);
        if let Some(target) = target {
            out.string(target);
        }
    });
    out.put(&[0]);
    true
}

pub(crate) fn links(text: &[u16], code: &[usize], output: &mut [u8]) -> bool {
    let (pairs, rest) = code.as_chunks::<2>();
    if !rest.is_empty() || u32::try_from(text.len()).is_err() {
        return false;
    }
    let mut from = 0;
    for &[start, end] in pairs {
        if start < from || start > end || end > text.len() {
            return false;
        }
        from = end;
    }
    let Some((header, data)) = output.split_at_mut_checked(size_of::<u32>()) else {
        return false;
    };
    let mut out = Output(data);
    let mut count = 0;
    let max_marks = text.len() / b"[]()".len();
    if max_marks <= out.0.len() / Output::MARK_BYTES {
        each_mark_with_edges(text, pairs, |mark| {
            out.mark(mark);
            count += 1;
        });
    } else {
        let Some(written) = write_bounded_marks(text, pairs, &mut out) else {
            return false;
        };
        count = written;
    }
    Output(header).number(count);
    true
}

#[cold]
fn write_bounded_marks(text: &[u16], pairs: &[[usize; 2]], out: &mut Output<'_>) -> Option<usize> {
    let mut marks = Vec::new();
    each_mark_with_edges(text, pairs, |mark| marks.push(mark));
    let count = marks.len();
    if count > out.0.len() / Output::MARK_BYTES {
        return None;
    }
    for mark in marks {
        out.mark(mark);
    }
    Some(count)
}

pub(crate) fn template(options: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            Some(Mutex::new(Template::with_search(
                text(input)?,
                search(options),
            )))
        },
    )
}

pub(crate) fn insert(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let template = find::<Mutex<Template>>(id)?;
        Some(template.lock().ok()?.insert(text(input)?).into_bytes())
    })
}

pub(crate) fn substitute(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let template = find::<Mutex<Template>>(id)?;
        Some(template.lock().ok()?.substituted(text(input)?).into_bytes())
    })
}

pub(crate) fn plain_runs(
    id: u64,
    input: Option<&[u8]>,
    marked: bool,
    emphasize: bool,
) -> LoomBridgeAnswer {
    bytes(|| {
        let template = find::<Mutex<Template>>(id)?;
        let runs = template
            .lock()
            .ok()?
            .runs_with_markers(text(input?)?, marked, emphasize);
        let capacity = runs.iter().map(|(text, _)| text.len() + 5).sum();
        let mut out = Vec::with_capacity(capacity);
        for (text, bold) in runs {
            out.extend((text.len() as u32).to_le_bytes());
            out.extend_from_slice(text.as_bytes());
            out.push(u8::from(bold));
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DONE, REFUSED, free};

    #[test]
    fn refuses_invalid_text_and_code_ranges() {
        assert!(!parse(1, &[0xff], &mut [0; 16]));
        for code in [&[0][..], &[0, 2], &[1, 0], &[0, 1, 0, 1]] {
            assert!(!links(&[0], code, &mut [0; 4]));
        }
    }

    #[test]
    fn link_marks_fit_without_touching_the_unused_bytes() {
        let text = b"[]()[]()".map(u16::from);
        let mut output = [0xa5; 48];
        assert!(!links(&text, &[], &mut output[..43]));
        assert_eq!(output, [0xa5; 48]);

        assert!(links(&text, &[], &mut output));
        let expected = [2_u32, 0, 1, 3, 0, 3, 4, 5, 7, 0, 7].map(u32::to_le_bytes);
        assert_eq!(&output[..44], expected.as_flattened());
        assert_eq!(&output[44..], &[0xa5; 4]);

        let mut one = [0xa5; 24];
        assert!(links(&text, &[0, 4], &mut one));
        let expected = [1_u32, 4, 5, 7, 0, 7].map(u32::to_le_bytes);
        assert_eq!(&one, expected.as_flattened());
    }

    #[test]
    fn a_template_lives_until_swift_releases_it() {
        let handle = template(0, b"7F");
        let marker = insert(handle.id, b"**x**");
        assert_eq!(marker.state, DONE);
        let text = find::<Vec<u8>>(marker.id).unwrap();
        let value = substitute(handle.id, &text);
        assert_eq!(find::<Vec<u8>>(value.id).unwrap().as_slice(), b"**x**");
        assert!(free(marker.id) && free(value.id) && free(handle.id));
        assert_eq!(insert(handle.id, b"x").state, REFUSED);
    }
}
