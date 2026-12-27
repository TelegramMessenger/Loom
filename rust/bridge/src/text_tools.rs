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

#[cfg(test)]
mod tests {
    use super::*;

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
