pub(crate) type Vector = [f32; 3];

pub(crate) const PI: f32 = f32::from_bits(0x4049_0fda);

pub(crate) fn least(a: f32, b: f32) -> f32 {
    if b < a { b } else { a }
}

pub(crate) fn most(a: f32, b: f32) -> f32 {
    if b >= a { b } else { a }
}

pub(crate) fn dot(a: Vector, b: Vector) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

pub(crate) fn length(a: Vector) -> f32 {
    dot(a, a).sqrt()
}

pub(crate) fn cross(a: Vector, b: Vector) -> Vector {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

pub(crate) fn difference(a: Vector, b: Vector) -> Vector {
    std::array::from_fn(|axis| a[axis] - b[axis])
}

pub(crate) fn divided(a: Vector, by: f32) -> Vector {
    a.map(|value| value / by)
}
