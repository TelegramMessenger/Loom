use crate::Rgba;

type Row = [f64; 8];

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rows(pub [Row; 4]);

const LAST: Row = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0];

const RGB_TO_YCC: Rows = Rows([
    [0.2126, 0.7152, 0.0722, 0.0, 0.0, 0.0, 0.0, 0.0],
    [-0.1146, -0.3854, 0.5, 0.0, 0.5, 0.0, 0.0, 0.0],
    [0.5, -0.4542, -0.0458, 0.0, 0.5, 0.0, 0.0, 0.0],
    LAST,
]);

const YCC_TO_RGB: Rows = Rows([
    [1.0, 0.0, 1.5748, 0.0, -0.7874, 0.0, 0.0, 0.0],
    [1.0, -0.187324, -0.468124, 0.0, 0.327724, 0.0, 0.0, 0.0],
    [1.0, 1.8556, 0.0, 0.0, -0.9278, 0.0, 0.0, 0.0],
    LAST,
]);

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ColorMatrix(pub [[f64; 5]; 3]);

impl ColorMatrix {
    pub const IDENTITY: ColorMatrix = ColorMatrix([
        [1.0, 0.0, 0.0, 0.0, 0.0],
        [0.0, 1.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0, 0.0],
    ]);

    pub const LUMA: [f64; 3] = [0.2126, 0.7152, 0.0722];
}

impl Rows {
    fn mixed(&self, row: &Row) -> Row {
        let mut out = [0.0; 8];
        for (weight, source) in row.iter().zip(&self.0) {
            for (o, s) in out.iter_mut().zip(source) {
                *o += weight * s;
            }
        }
        out[4] += row[4];
        out
    }

    fn after(&self, other: &Rows) -> Rows {
        Rows(other.0.map(|row| self.mixed(&row)))
    }

    pub fn composite(white: f64, black: f64, saturation: f64, fill: Option<Rgba>) -> Rows {
        let levels = Rows([
            [white - black, 0.0, 0.0, 0.0, black, 0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
            [0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0],
            LAST,
        ]);
        let grey = 0.5 - 0.5 * saturation;
        let sat = Rows([
            [1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
            [0.0, saturation, 0.0, 0.0, grey, 0.0, 0.0, 0.0],
            [0.0, 0.0, saturation, 0.0, grey, 0.0, 0.0, 0.0],
            LAST,
        ]);
        let mut t = RGB_TO_YCC.after(&levels).after(&sat).after(&YCC_TO_RGB);
        if let Some(f) = fill {
            for (row, channel) in t.0.iter_mut().zip([f.r, f.g, f.b]) {
                for v in row.iter_mut() {
                    *v *= 1.0 - f.a;
                }
                row[4] += channel * f.a;
            }
        }
        t
    }
}
