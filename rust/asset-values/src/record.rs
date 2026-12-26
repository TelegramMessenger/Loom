use loom_strings::{canonical, less, order};
use std::borrow::Cow;

pub struct Member {
    prefix: u64,
    pub key: u32,
    pub child: u32,
}

pub fn rises(a: &str, b: &str) -> bool {
    if a.is_ascii() && b.is_ascii() { a < b } else { order(a, b).is_lt() && less(a, b) }
}

pub fn sorted<'a>(count: usize, key: impl Fn(u32) -> &'a str, last_wins: bool) -> Vec<Member> {
    let (mut members, forms) = distinct(count, &key, last_wins);
    if !forms.is_empty() {
        for i in 1..members.len() {
            let mut place = i;
            while place > 0 && goes_back(members[place].key, members[place - 1].key, &key, &forms) {
                members.swap(place, place - 1);
                place -= 1;
            }
        }
    }
    members
}

pub fn distinct<'a>(count: usize, key: impl Fn(u32) -> &'a str, last_wins: bool) -> (Vec<Member>, Vec<Cow<'a, str>>) {
    let places = 0..count as u32;
    let is_plain = places.clone().all(|place| key(place).is_ascii());
    let forms: Vec<_> = if is_plain { Vec::new() } else { places.clone().map(|place| canonical(key(place))).collect() };
    let form = |place: u32| forms.get(place as usize).map_or_else(|| key(place), |form| form);
    let mut members: Vec<_> =
        places.map(|place| Member { prefix: prefix(form(place)), key: place, child: place }).collect();
    members.sort_unstable_by(|a, b| {
        let by_form = || form(a.key).cmp(form(b.key)).then(a.key.cmp(&b.key));
        a.prefix.cmp(&b.prefix).then_with(by_form)
    });
    members.dedup_by(|later, first| {
        let is_repeated = later.prefix == first.prefix && form(later.key) == form(first.key);
        if is_repeated && last_wins {
            first.child = later.child;
        }
        is_repeated
    });
    (members, forms)
}

fn goes_back<'a>(member: u32, before: u32, key: impl Fn(u32) -> &'a str, forms: &[Cow<str>]) -> bool {
    let (text, text_before) = (key(member), key(before));
    text.len() < text_before.len()
        && (text_before.starts_with(text) || forms[member as usize].starts_with(&*forms[before as usize]))
}

fn prefix(text: &str) -> u64 {
    let mut bytes = [0; 8];
    let size = text.len().min(8);
    bytes[..size].copy_from_slice(&text.as_bytes()[..size]);
    u64::from_be_bytes(bytes)
}
