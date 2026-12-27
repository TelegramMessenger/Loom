pub const HIGHLIGHT_BLUR: f64 = 2.0;

type Matrix = [f64; 20];

fn matrix(rows: [[f64; 4]; 3]) -> Matrix {
    let mut out = [0.0; 20];
    for (row, values) in rows.iter().enumerate() {
        out[row * 5..row * 5 + 3].copy_from_slice(&values[..3]);
        out[row * 5 + 4] = values[3];
    }
    out[18] = 1.0;
    out
}

fn diagonal(value: f64, offset: f64) -> Matrix {
    matrix(std::array::from_fn(|row| {
        std::array::from_fn(|c| {
            if c == 3 {
                offset
            } else if c == row {
                value
            } else {
                0.0
            }
        })
    }))
}

pub fn same() -> Matrix {
    diagonal(1.0, 0.0)
}

pub fn highlight(dark: bool) -> Matrix {
    if dark {
        [
            1.1298, -0.2361, -0.0237, 0.0, -0.07, -0.0701, 0.964, -0.0238, 0.0, -0.07, -0.0702,
            -0.236, 1.1762, 0.0, -0.07, 0.0, 0.0, 0.0, 1.0, 0.0,
        ]
    } else {
        [
            1.1851, -0.0502, -0.005, 0.0, -0.2, -0.0149, 1.1499, -0.0051, 0.0, -0.2, -0.0149,
            -0.05, 1.1949, 0.0, -0.2, 0.0, 0.0, 0.0, 1.0, 0.0,
        ]
    }
}

pub fn neutral(dark: bool) -> Matrix {
    diagonal(0.3125, if dark { 0.9375 } else { -0.25 })
}

pub fn selected(color: &[f64], dark: bool) -> Matrix {
    let [r, g, b] = match color {
        [r, g, b, ..] => [*r, *g, *b],
        _ => return neutral(dark),
    };
    let high = [g, b]
        .iter()
        .fold(r, |top, &v| if top < v { v } else { top });
    let low = [g, b]
        .iter()
        .fold(r, |bottom, &v| if v < bottom { v } else { bottom });
    if (high - low)
        .partial_cmp(&(0.05 * high))
        .is_none_or(|order| order.is_le())
    {
        return neutral(dark);
    }
    let saturation = 1.0 - low / high;
    let weights = [r, g, b].map(|v| if dark { v } else { 1.0 - v });
    let length = weights.iter().fold(0.0, |sum, w| sum + w * w);
    matrix(std::array::from_fn(|row| {
        let gain = (if dark { 0.5 } else { 0.15 * (1.0 + color[row]) }) * saturation / length;
        let slope: [f64; 3] = std::array::from_fn(|c| {
            weights[c] * gain
                + if c == row {
                    0.5 * (1.0 - saturation)
                } else {
                    0.0
                }
        });
        let total = slope.iter().fold(0.0, |sum, v| sum + v);
        [
            slope[0],
            slope[1],
            slope[2],
            color[row] - if dark { 0.0 } else { total },
        ]
    }))
}

pub fn blend(matrix: &Matrix, color: &[f64], amount: f64) -> Matrix {
    if color.len() < 3 {
        return *matrix;
    }
    std::array::from_fn(|index| {
        if index >= 15 {
            matrix[index]
        } else {
            matrix[index] * amount
                + if index % 5 == 4 {
                    color[index / 5] * (1.0 - amount)
                } else {
                    0.0
                }
        }
    })
}
