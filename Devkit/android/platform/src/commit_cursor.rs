use super::PlatformInputHandler;
use std::ops::Range;

pub(super) fn commit(handler: &mut PlatformInputHandler, range: Option<Range<usize>>, text: &str, cursor: i32) {
    let before = if cursor <= 0 {
        range.clone()
            .or_else(|| handler.marked_text_range())
            .or_else(|| handler.selected_text_range(true).map(|selection| selection.range))
            .map(|target| target.start.saturating_sub(cursor.unsigned_abs() as usize))
    } else {
        None
    };
    handler.replace_text_in_range(range, text);
    if let Some(at) = before {
        handler.set_selected_text_range(at..at);
    } else if cursor > 1 && let Some(selection) = handler.selected_text_range(true) {
        let end = selection.range.end;
        let mut adjusted = None;
        let _ = handler.text_for_range(end..end.saturating_add((cursor - 1) as usize), &mut adjusted);
        if let Some(tail) = adjusted && tail.end > end {
            handler.set_selected_text_range(tail.end..tail.end);
        }
    }
}
