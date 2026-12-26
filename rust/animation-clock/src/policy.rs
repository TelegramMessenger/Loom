use crate::pacer::FramePacer;
use crate::swift;

fn min_rate(x: f32, y: f32) -> f32 {
    if y < x { y } else { x }
}

fn max_rate(x: f32, y: f32) -> f32 {
    if y >= x { y } else { x }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RatePreference {
    pub minimum: f32,
    pub maximum: f32,
    pub preferred: f32,
}

impl RatePreference {
    pub fn steady(rate: f32) -> Self {
        Self { minimum: rate, maximum: rate, preferred: rate }
    }

    pub fn fast(screen_rate: f32, low_power: bool) -> Option<Self> {
        if low_power || screen_rate.is_nan() || screen_rate < 80.0 {
            return None;
        }
        let top = min_rate(120.0, screen_rate);
        Some(Self { minimum: 80.0, maximum: top, preferred: top })
    }

    pub fn resolve(wants_fast: bool, paced_rate: Option<f32>, max_rate_value: f32, screen_rate: f32, low_power: bool) -> Option<Self> {
        if wants_fast {
            return match paced_rate {
                Some(rate) => Some(Self::steady(rate)),
                None => Self::fast(screen_rate, low_power),
            };
        }
        let rate = paced_rate.unwrap_or(max_rate_value);
        (rate > 0.0).then(|| Self { minimum: min_rate(rate, 10.0), maximum: rate, preferred: rate })
    }
}

pub const UNTRUSTED_FRAME_RATE: f64 = 30.0;
pub const MIN_FRAME_PERIOD: f64 = 1.0 / 480.0;
pub const MAX_FRAME_PERIOD: f64 = 0.1;

pub fn clamped_frame_period(delta: f64) -> f64 {
    swift::min(swift::max(delta, MIN_FRAME_PERIOD), MAX_FRAME_PERIOD)
}

pub fn clamped_requested_fps(max_fps: f64, untrusted: bool) -> f64 {
    let mut fps = if max_fps.is_finite() { swift::max(0.0, max_fps) } else { 0.0 };
    if untrusted {
        fps = if fps > 0.0 { swift::min(fps, UNTRUSTED_FRAME_RATE) } else { UNTRUSTED_FRAME_RATE };
    }
    fps
}

pub fn clamped_bench_rate(rate: i64) -> i64 {
    rate.clamp(1, 240)
}

pub fn top_rate(cap: f32, screen_rate: f32) -> f32 {
    min_rate(cap, screen_rate)
}

pub fn divisor(screen_rate: f32, paced_screen_rate: f32, fixed: Option<i64>, system_capped: bool, pacer_divisor: i64) -> i64 {
    let ok = screen_rate >= paced_screen_rate;
    if !ok {
        return 1;
    }
    if let Some(fixed) = fixed {
        return fixed;
    }
    pacer_divisor.max(if system_capped { 2 } else { 1 })
}

pub fn paced_rate(divisor: i64, top_rate: f32, requested_rate: f32) -> Option<f32> {
    if divisor <= 1 {
        return None;
    }
    let rate = top_rate / divisor as f32;
    (requested_rate > rate).then_some(rate)
}

pub fn should_pace(is_auto_mode: bool, screen_rate: f32, paced_screen_rate: f32, requested_rate: f32, top_rate: f32) -> bool {
    is_auto_mode && screen_rate >= paced_screen_rate && requested_rate > top_rate / FramePacer::LOWEST as f32
}

pub fn desired_timer_rate(wants_fast: bool, screen_rate: f32, max_rate_value: f32, paced_rate: Option<f32>) -> f64 {
    let rate = if wants_fast {
        f64::from(max_rate(60.0, screen_rate))
    } else if max_rate_value > 0.0 {
        f64::from(max_rate_value)
    } else {
        60.0
    };
    paced_rate.map_or(rate, |paced| swift::min(rate, f64::from(paced)))
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum RateMode {
    Auto,
    Native,
    Fixed(f64),
}

impl RateMode {
    pub fn parse(setting: &str) -> Option<Self> {
        let setting = setting.to_lowercase();
        match setting.as_str() {
            "auto" => Some(Self::Auto),
            "native" | "max" => Some(Self::Native),
            _ => {
                let rate: f64 = setting.parse().ok().filter(|rate: &f64| rate.is_finite() && *rate > 0.0)?;
                Some(if rate >= 120.0 { Self::Native } else { Self::Fixed(rate) })
            }
        }
    }

    pub fn divisor(self, top: f64) -> Option<i64> {
        match self {
            Self::Auto => None,
            Self::Native => Some(1),
            Self::Fixed(rate) => {
                let ok = rate.is_finite() && rate > 0.0 && top.is_finite() && top > 0.0;
                if !ok {
                    return Some(1);
                }
                let ratio = (top / rate).round();
                Some(swift::min(FramePacer::LOWEST as f64, swift::max(1.0, ratio)) as i64)
            }
        }
    }
}
