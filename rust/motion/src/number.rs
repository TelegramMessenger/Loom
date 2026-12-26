pub(crate) fn min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

pub(crate) fn max(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

pub(crate) fn unit(value: f64) -> f64 {
    min(1.0, max(0.0, value))
}
