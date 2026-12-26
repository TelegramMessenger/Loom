const MAX_DEPTH: usize = 16;
const MAX_CHILDREN: usize = 64;

#[derive(Clone, Copy)]
pub struct Element {
    pub tag: u8,
    pub start: usize,
    pub from: usize,
    pub to: usize,
    pub end: usize,
    pub definite: bool,
    pub minimal: bool,
}

impl Element {
    pub fn content<'a>(&self, bytes: &'a [u8]) -> &'a [u8] {
        &bytes[self.from..self.to]
    }

    pub fn whole<'a>(&self, bytes: &'a [u8]) -> &'a [u8] {
        &bytes[self.start..self.end]
    }

    pub fn is(&self, bytes: &[u8], tag: u8, content: &[u8]) -> bool {
        self.tag == tag && self.content(bytes) == content
    }
}

pub fn element(bytes: &[u8], offset: usize, depth: usize) -> Option<Element> {
    if depth > MAX_DEPTH {
        return None;
    }
    let [tag, first] = *bytes.get(offset..)?.first_chunk()?;
    if tag & 0x1f == 0x1f {
        return None;
    }
    let mut from = offset + 2;
    if first == 0x80 {
        return indefinite(bytes, tag, offset, depth);
    }
    let mut length = usize::from(first);
    let mut minimal = true;
    if first > 0x80 {
        let count = length - 0x80;
        if count > 3 {
            return None;
        }
        let digits = bytes.get(from..from + count)?;
        length = digits
            .iter()
            .fold(0, |sum, &byte| sum << 8 | usize::from(byte));
        from += count;
        minimal = length >= 0x80 && length >> (8 * (count - 1)) != 0;
    }
    if length > bytes.len() - from {
        return None;
    }
    let to = from + length;
    Some(Element {
        tag,
        start: offset,
        from,
        to,
        end: to,
        definite: true,
        minimal,
    })
}

fn indefinite(bytes: &[u8], tag: u8, start: usize, depth: usize) -> Option<Element> {
    if tag & 0x20 == 0 {
        return None;
    }
    let from = start + 2;
    let mut to = from;
    while bytes.get(to..to + 2)? != [0, 0] {
        to = element(bytes, to, depth + 1)?.end;
    }
    Some(Element {
        tag,
        start,
        from,
        to,
        end: to + 2,
        definite: false,
        minimal: false,
    })
}

pub fn children(bytes: &[u8], parent: &Element, depth: usize) -> Option<Vec<Element>> {
    if parent.tag & 0x20 == 0 {
        return None;
    }
    let mut found = Vec::new();
    let mut cursor = parent.from;
    while cursor < parent.to {
        if found.len() == MAX_CHILDREN {
            return None;
        }
        let child = element(bytes, cursor, depth).filter(|child| child.end <= parent.to)?;
        found.push(child);
        cursor = child.end;
    }
    Some(found)
}

pub fn is_canonical(bytes: &[u8], element: &Element, depth: usize) -> bool {
    element.minimal
        && (element.tag & 0x20 == 0
            || children(bytes, element, depth + 1).is_some_and(|parts| {
                parts
                    .iter()
                    .all(|part| is_canonical(bytes, part, depth + 1))
            }))
}

pub fn algorithm<'a>(bytes: &'a [u8], sequence: &Element, depth: usize) -> Option<&'a [u8]> {
    let parts = children(bytes, sequence, depth)?;
    let has_no_parameters = match parts[..] {
        [_] => true,
        [_, parameters] => parameters.is(bytes, 0x05, &[]),
        _ => false,
    };
    (has_no_parameters && parts[0].tag == 0x06 && parts[0].from < parts[0].to)
        .then(|| parts[0].content(bytes))
}

pub fn integers(bytes: &[u8]) -> Option<(&[u8], &[u8])> {
    let root = element(bytes, 0, 0)?;
    if root.tag != 0x30 || !root.minimal || root.end != bytes.len() {
        return None;
    }
    match children(bytes, &root, 1)?[..] {
        [first, second] => Some((unsigned(bytes, &first)?, unsigned(bytes, &second)?)),
        _ => None,
    }
}

fn unsigned<'a>(bytes: &'a [u8], element: &Element) -> Option<&'a [u8]> {
    if element.tag != 0x02 || !element.minimal {
        return None;
    }
    match element.content(bytes) {
        [] | [0x80..=0xff, ..] | [0, 0..=0x7f, ..] => None,
        [0, rest @ ..] if !rest.is_empty() => Some(rest),
        value => Some(value),
    }
}
