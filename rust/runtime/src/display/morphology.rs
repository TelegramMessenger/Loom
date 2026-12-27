use super::Rgba;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Morphology {
    pub radius: f64,
    pub blur: f64,
    pub threshold: Option<[f64; 2]>,
    pub invert: bool,
    pub tint: Rgba,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum AlphaFilter {
    Morphology(f64),
    Blur(f64),
    Matrix { gain: f64, bias: f64, rgb: [f64; 3] },
    Clamp,
}

impl Morphology {
    pub fn filters(self) -> impl Iterator<Item = AlphaFilter> {
        let [red, green, blue, alpha] = self.tint;
        let (gain, bias) = if self.invert {
            (-alpha, alpha)
        } else {
            (alpha, 0.)
        };
        [
            (self.radius != 0.).then_some(AlphaFilter::Morphology(self.radius)),
            (self.blur > 0.).then_some(AlphaFilter::Blur(self.blur)),
            self.threshold.map(|[gain, bias]| AlphaFilter::Matrix {
                gain,
                bias,
                rgb: [0.; 3],
            }),
            self.threshold.map(|_| AlphaFilter::Clamp),
            Some(AlphaFilter::Matrix {
                gain,
                bias,
                rgb: [red, green, blue],
            }),
        ]
        .into_iter()
        .flatten()
    }
}
