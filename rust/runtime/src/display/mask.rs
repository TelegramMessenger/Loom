use super::effects::{Cap, Join, MaskKind};
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq)]
pub enum MaskOperand {
    Shape(MaskKind),
    Path {
        data: Arc<str>,
        outline: Vec<f64>,
        stroke: f64,
        trim: Option<[f64; 2]>,
        cap: Cap,
        join: Join,
        even_odd: bool,
    },
    Image {
        name: Arc<str>,
        slice: Option<Arc<str>>,
        asset_scale: Option<f64>,
        fallback: Option<MaskKind>,
    },
    Sweep {
        thinking: bool,
        band: Option<f64>,
        alpha: f64,
        period: f64,
    },
    Shimmer,
}

impl MaskOperand {
    pub fn kind(&self) -> MaskKind {
        match self {
            Self::Shape(kind) => *kind,
            Self::Path { .. } => MaskKind::Path,
            Self::Image { .. } => MaskKind::Image,
            Self::Sweep { .. } => MaskKind::Sweep,
            Self::Shimmer => MaskKind::Shimmer,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct MaskBand {
    pub center: f64,
    pub reach: f64,
    pub middle: f64,
    pub rest: f64,
}
impl MaskBand {
    pub fn alpha(self, x: f64) -> f64 {
        if self.reach > 0.0 {
            self.middle
                + (self.rest - self.middle) * ((x - self.center).abs() / self.reach).min(1.0)
        } else {
            self.rest
        }
    }
}
impl MaskOperand {
    pub fn at(&self, width: f64, time: f64) -> Option<MaskBand> {
        use loom_motion::{Preset, TimingCurve};
        let phase = |period, curve: Preset| {
            let t = time % period;
            let t = if t < 0.0 { t + period } else { t };
            TimingCurve::new(curve.control_points()).value(t / period)
        };
        match self {
            Self::Sweep {
                thinking,
                band,
                alpha,
                period,
            } => {
                let band = band
                    .unwrap_or(if *thinking { width.max(80.) } else { 80. })
                    .max(1.);
                let progress = phase(
                    period.clamp(0.05, 60.),
                    if *thinking {
                        Preset::EaseInOut
                    } else {
                        Preset::EaseOut
                    },
                );
                Some(MaskBand {
                    center: (width + band) * progress - band / 2.,
                    reach: band / 2.,
                    middle: alpha.clamp(0., 1.),
                    rest: 1.,
                })
            }
            Self::Shimmer => {
                let t = phase(1.6, Preset::EaseInOut);
                let center = width * (-0.3 + (1.3 - (-0.3)) * t);
                Some(MaskBand {
                    center,
                    reach: width * (0.0 + 1.6 * t) - center,
                    middle: 1.,
                    rest: 0.35,
                })
            }
            _ => None,
        }
    }
}

impl MaskOperand {
    pub fn slice_center(&self, width: usize, height: usize) -> Option<crate::model::Frame> {
        let Self::Image {
            slice: Some(mode),
            asset_scale: Some(scale),
            ..
        } = self
        else {
            return None;
        };
        if !scale.is_finite() || *scale <= 0. {
            return None;
        }
        let (prefix, fields) = mode.trim().split_once(char::is_whitespace)?;
        if prefix != "slice" {
            return None;
        }
        let mut caps = fields
            .split(|c: char| c.is_whitespace() || c == ',')
            .filter(|s| !s.is_empty());
        let mut next = || {
            caps.next()?
                .parse::<f64>()
                .ok()
                .filter(|v| v.is_finite() && *v >= 0.)
        };
        let (top, left, bottom, right) = (next()?, next()?, next()?, next()?);
        if caps.next().is_some() {
            return None;
        }
        fn span(length: f64, first: f64, last: f64) -> Option<(f64, f64)> {
            if !length.is_finite() || length <= 0. {
                return None;
            }
            if first + last == 0. {
                return Some((0., 1.));
            }
            let end = first + last + 1.;
            (end <= length).then(|| ((first + 0.49) / length, (length - end + 0.02) / length))
        }
        let (x, width) = span(width as f64 / scale, left, right)?;
        let (y, height) = span(height as f64 / scale, top, bottom)?;
        Some(crate::model::Frame {
            x,
            y,
            width,
            height,
        })
    }
}

impl MaskKind {
    pub fn shell(self, mut frame: crate::model::Frame) -> Option<super::Shell> {
        match self {
            Self::Circle => {
                let dx = ((frame.width - frame.height) / 2.).max(0.);
                let dy = ((frame.height - frame.width) / 2.).max(0.);
                frame.x += dx;
                frame.y += dy;
                frame.width -= 2. * dx;
                frame.height -= 2. * dy;
            }
            Self::Capsule => {}
            _ => return None,
        }
        Some(super::Shell {
            frame,
            radii: [frame.width.min(frame.height) / 2.; 4],
            smooth: false,
        })
    }
}
