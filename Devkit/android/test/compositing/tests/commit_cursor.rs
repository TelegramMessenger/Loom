#![forbid(unsafe_code)]

#[path = "../../../platform/src/commit_cursor.rs"]
mod commit_cursor;

use commit_cursor::commit;
use std::ops::Range;

#[derive(Clone)]
struct Selection {
    range: Range<usize>,
}

struct PlatformInputHandler {
    text: Vec<u16>,
    selection: Selection,
    marked: Option<Range<usize>>,
}

impl PlatformInputHandler {
    fn new() -> Self {
        Self { text: "abcd".encode_utf16().collect(), selection: Selection { range: 2..2 }, marked: None }
    }

    fn selected_text_range(&mut self, _: bool) -> Option<Selection> {
        Some(self.selection.clone())
    }

    fn marked_text_range(&mut self) -> Option<Range<usize>> {
        self.marked.clone()
    }

    fn replace_text_in_range(&mut self, range: Option<Range<usize>>, text: &str) {
        let range = range.or(self.marked.take()).unwrap_or_else(|| self.selection.range.clone());
        let end = range.start + text.encode_utf16().count();
        self.text.splice(range, text.encode_utf16());
        self.selection.range = end..end;
    }

    fn text_for_range(&mut self, range: Range<usize>, adjusted: &mut Option<Range<usize>>) -> Option<String> {
        let end = range.end.min(self.text.len());
        *adjusted = Some(range.start..end);
        String::from_utf16(&self.text[range.start..end]).ok()
    }

    fn set_selected_text_range(&mut self, range: Range<usize>) {
        self.selection.range = range;
    }
}

#[test]
fn zero_places_the_next_commit_before_the_inserted_text() {
    let mut field = PlatformInputHandler::new();
    commit(&mut field, None, "🙂", 0);
    commit(&mut field, None, "!", 1);
    assert_eq!(String::from_utf16(&field.text).unwrap(), "ab!🙂cd");
}

#[test]
fn negative_offsets_start_at_the_mark_not_the_caret() {
    let mut field = PlatformInputHandler::new();
    field.marked = Some(1..3);
    commit(&mut field, None, "x", -1);
    assert_eq!(field.selection.range, 0..0);
}

#[test]
fn explicit_replacements_use_their_own_start_and_actual_utf16_end() {
    let mut field = PlatformInputHandler::new();
    commit(&mut field, Some(1..3), "🙂", 2);
    assert_eq!(field.selection.range, 4..4);
    commit(&mut field, Some(1..3), "x", 0);
    assert_eq!(field.selection.range, 1..1);
}

#[test]
fn requests_beyond_the_field_stop_at_its_edges() {
    let mut field = PlatformInputHandler::new();
    commit(&mut field, None, "x", i32::MAX);
    assert_eq!(field.selection.range, 5..5);
    commit(&mut field, None, "y", -100);
    assert_eq!(field.selection.range, 0..0);
}

#[test]
fn one_leaves_the_default_caret_after_the_commit() {
    let mut field = PlatformInputHandler::new();
    commit(&mut field, None, "🙂", 1);
    assert_eq!(field.selection.range, 4..4);
}
