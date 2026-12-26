pub(crate) const HALF_TURN: f32 = f32::from_bits(0x4049_0FDA);

#[inline(always)]
pub(crate) fn max<T: PartialOrd>(a: T, b: T) -> T {
    if b >= a { b } else { a }
}

#[inline(always)]
pub(crate) fn min<T: PartialOrd>(a: T, b: T) -> T {
    if b < a { b } else { a }
}
