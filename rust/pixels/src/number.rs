use std::cmp::Ordering;

pub(crate) fn least<T: PartialOrd>(a: T, b: T) -> T {
    if b < a { b } else { a }
}

pub(crate) fn most<T: PartialOrd>(a: T, b: T) -> T {
    if b >= a { b } else { a }
}

pub(crate) fn lower(a: f64, b: f64) -> f64 {
    if a <= b || b.is_nan() { a } else { b }
}

pub(crate) fn upper(a: f64, b: f64) -> f64 {
    if a > b || b.is_nan() { a } else { b }
}

pub(crate) fn floor(value: f64) -> i64 {
    let whole = value as i64;
    if whole as f64 > value { whole - 1 } else { whole }
}

pub(crate) fn sort_by_place<T: Copy>(items: &mut [T], place: impl Fn(&T) -> f64) {
    if items.len() < 64 || items.iter().any(|item| place(item).is_nan()) {
        for end in 1..items.len() {
            let item = items[end];
            let mut at = end;
            while at > 0 && place(&item) < place(&items[at - 1]) {
                items[at] = items[at - 1];
                at -= 1;
            }
            items[at] = item;
        }
    } else {
        items.sort_by(|a, b| place(a).partial_cmp(&place(b)).unwrap_or(Ordering::Equal));
    }
}
