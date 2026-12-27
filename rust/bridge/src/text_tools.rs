#![forbid(unsafe_code)]

pub(crate) fn links(text: &[u16], answer: &mut [u32]) -> bool {
    let Some((count, ends)) = answer.split_first_mut() else {
        return false;
    };
    if u32::try_from(text.len()).is_err() {
        return false;
    }
    let links = loom_text_tools::links(text);
    *count = links.len() as u32;
    for (place, link) in ends.as_chunks_mut().0.iter_mut().zip(links) {
        *place = [link.start as u32, link.end as u32];
    }
    true
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub(crate) struct LoomTextWindow {
    old_start: usize,
    old_end: usize,
    new_start: usize,
    new_end: usize,
}

pub(crate) fn window(old: &[u16], new: &[u16], spaces: bool) -> LoomTextWindow {
    let found = loom_text_tools::window(old, new, spaces);
    LoomTextWindow {
        old_start: found.old.start,
        old_end: found.old.end,
        new_start: found.new.start,
        new_end: found.new.end,
    }
}

pub(crate) fn pairs(
    old: &[u16],
    new: &[u16],
    part: LoomTextWindow,
    whole: bool,
    matches: &mut [u32],
) -> bool {
    if u32::try_from(old.len().max(new.len())).is_err() {
        return false;
    }
    let window = loom_text_tools::Window {
        old: part.old_start..part.old_end,
        new: part.new_start..part.new_end,
    };
    if old.get(window.old.clone()).is_none()
        || new.get(window.new.clone()).is_none()
        || matches.len() != window.old.len()
    {
        return false;
    }
    let found = if whole {
        if window.old != (0..old.len()) || window.new != (0..new.len()) {
            return false;
        }
        loom_text_tools::pairs(old, new)
    } else {
        loom_text_tools::pairs_in(old, new, &window)
    };
    for run in found.runs() {
        let start = run.old as usize - window.old.start;
        for (i, slot) in matches[start..start + run.count as usize]
            .iter_mut()
            .enumerate()
        {
            *slot = run.new + i as u32 + 1;
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matching_a_range_keeps_zero_distinct_from_an_unpaired_letter() {
        let old: Vec<_> = "old a b".encode_utf16().collect();
        let new: Vec<_> = "a b".encode_utf16().collect();
        let part = LoomTextWindow {
            old_start: 4,
            old_end: 7,
            new_start: 0,
            new_end: 3,
        };
        let mut matches = [0; 3];
        assert!(!pairs(&old, &new, part, false, &mut matches[..2]));
        assert!(pairs(&old, &new, part, false, &mut matches));
        assert_eq!(matches, [1, 0, 3]);
    }

    #[test]
    fn the_number_of_links_comes_first_and_the_links_that_fit() {
        let text: Vec<u16> = "a.de (b.de) c.de".encode_utf16().collect();
        for (room, expected) in [
            (1, vec![3]),
            (4, vec![3, 0, 4, 0]),
            (7, vec![3, 0, 4, 6, 10, 12, 16]),
            (9, vec![3, 0, 4, 6, 10, 12, 16, 0, 0]),
        ] {
            let mut answer = vec![0; room];
            assert!(links(&text, &mut answer));
            assert_eq!(answer, expected);
        }
        assert!(!links(&text, &mut []));
    }
}
