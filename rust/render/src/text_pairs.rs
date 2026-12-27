use std::ops::Range;

fn matches(a: &[&str], b: &[&str], cells: usize) -> Vec<(usize, usize)> {
    let head = a.iter().zip(b).take_while(|(x, y)| x == y).count();
    let tail = a[head..]
        .iter()
        .rev()
        .zip(b[head..].iter().rev())
        .take_while(|(x, y)| x == y)
        .count();
    let mut result: Vec<_> = (0..head).map(|i| (i, i)).collect();
    let (n, m) = (a.len() - head - tail, b.len() - head - tail);
    if n > 0 && m > 0 && n <= cells / m {
        let cols = m + 1;
        let mut table = vec![0u16; (n + 1) * cols];
        for i in (0..n).rev() {
            for j in (0..m).rev() {
                let at = i * cols + j;
                table[at] = if a[head + i] == b[head + j] {
                    1 + table[at + cols + 1]
                } else {
                    table[at + 1].max(table[at + cols])
                };
            }
        }
        let (mut i, mut j) = (0, 0);
        while i < n && j < m {
            let at = i * cols + j;
            if a[head + i] == b[head + j] {
                result.push((head + i, head + j));
                i += 1;
                j += 1;
            } else if table[at + cols] >= table[at + 1] {
                i += 1
            } else {
                j += 1
            }
        }
    }
    result.extend((0..tail).map(|i| (a.len() - tail + i, b.len() - tail + i)));
    result
}

struct Tokens<'a> {
    text: Vec<&'a str>,
    starts: Vec<usize>,
}

fn tokens<'a>(value: &'a str, letters: &[Range<usize>]) -> Tokens<'a> {
    let mut text = Vec::new();
    let mut starts = Vec::new();
    let mut i = 0;
    while i < letters.len() {
        let start = letters[i].start;
        starts.push(i);
        let word = |i: usize| {
            value[letters[i].clone()]
                .chars()
                .next()
                .is_some_and(char::is_alphanumeric)
        };
        let is_word = word(i);
        i += 1;
        while is_word && i < letters.len() && letters[i - 1].end == letters[i].start && word(i) {
            i += 1;
        }
        text.push(&value[start..letters[i - 1].end]);
    }
    starts.push(i);
    Tokens { text, starts }
}

pub fn pairs(old: &str, a: &[Range<usize>], new: &str, b: &[Range<usize>]) -> Vec<Option<usize>> {
    let left: Vec<_> = a.iter().map(|r| &old[r.clone()]).collect();
    let right: Vec<_> = b.iter().map(|r| &new[r.clone()]).collect();
    let mut hits = vec![None; a.len()];
    let head = left.iter().zip(&right).take_while(|(x, y)| x == y).count();
    let tail = left[head..]
        .iter()
        .rev()
        .zip(right[head..].iter().rev())
        .take_while(|(x, y)| x == y)
        .count();
    for i in 0..head {
        hits[i] = Some(i);
    }
    for i in 0..tail {
        hits[a.len() - 1 - i] = Some(b.len() - 1 - i);
    }
    let x = tokens(old, &a[head..a.len() - tail]);
    let y = tokens(new, &b[head..b.len() - tail]);
    let (mut lo, mut ro) = (head, head);
    for (i, j) in matches(&x.text, &y.text, 40000)
        .into_iter()
        .chain([(x.text.len(), y.text.len())])
    {
        let (hi, ri) = (head + x.starts[i], head + y.starts[j]);
        let count = (hi - lo).max(ri - ro);
        if lo < hi && ro < ri && count <= 48 {
            let shared = matches(&left[lo..hi], &right[ro..ri], 48 * 48);
            if shared.len() * 2 >= count {
                for (u, v) in shared {
                    hits[lo + u] = Some(ro + v);
                }
            }
        }
        if i == x.text.len() {
            break;
        }
        lo = head + x.starts[i + 1];
        ro = head + y.starts[j + 1];
        for k in 0..(lo - hi).min(ro - ri) {
            hits[hi + k] = Some(ri + k);
        }
    }
    hits
}

#[cfg(test)]
mod tests {
    use super::*;
    fn links(a: &str, b: &str) -> Vec<Option<usize>> {
        let ranges = |s: &str| {
            s.char_indices()
                .filter(|(_, c)| !c.is_whitespace())
                .map(|(i, c)| i..i + c.len_utf8())
                .collect::<Vec<_>>()
        };
        pairs(a, &ranges(a), b, &ranges(b))
    }
    #[test]
    fn text_morph_pairs_keep_edges_and_require_half_of_an_edited_word() {
        assert_eq!(links("125", "456"), [None, None, None]);
        assert_eq!(links("125", "12"), [Some(0), Some(1), None]);
        assert_eq!(links("125", "125 +30"), [Some(0), Some(1), Some(2)]);
        assert_eq!(links("a12b", "c12d"), [None, Some(1), Some(2), None]);
        assert_eq!(links("a ✦ b", "xyz ✦ uv"), [None, Some(3), None]);
    }
}
