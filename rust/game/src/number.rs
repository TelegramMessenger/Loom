#[inline(always)]
pub(crate) fn max<T: PartialOrd>(a: T, b: T) -> T {
    if b >= a { b } else { a }
}

#[inline(always)]
pub(crate) fn min<T: PartialOrd>(a: T, b: T) -> T {
    if b < a { b } else { a }
}
