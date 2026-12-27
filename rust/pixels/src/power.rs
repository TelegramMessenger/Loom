const PLACES: usize = 32;
const TERMS: usize = 5;
const DOUBT: f64 = 1e-11;

pub(crate) struct Power {
    exponent: f64,
    scales: [f64; 16],
    places: [(f64, f64); PLACES],
    series: [f64; TERMS],
}

impl Power {
    pub fn new(exponent: f64) -> Self {
        let mut series = [exponent; TERMS];
        for index in 1..TERMS {
            series[index] = series[index - 1] * (exponent - index as f64) / (index + 1) as f64;
        }
        Self {
            exponent,
            scales: std::array::from_fn(|halvings| (-(halvings as f64) * exponent).exp2()),
            places: std::array::from_fn(|index| {
                let middle = 1.0 + (index as f64 + 0.5) / PLACES as f64;
                (1.0 / middle, middle.powf(exponent))
            }),
            series,
        }
    }

    #[inline(always)]
    pub fn of(&self, value: f64, finish: impl Fn(f64) -> f64) -> f32 {
        if let Some(near) = self.near(value) {
            let (low, high) = (finish(near * (1.0 - DOUBT)) as f32, finish(near * (1.0 + DOUBT)) as f32);
            if low == high {
                return low;
            }
        }
        finish(value.powf(self.exponent)) as f32
    }

    #[inline(always)]
    fn near(&self, value: f64) -> Option<f64> {
        let bits = value.to_bits();
        let scale = self.scales.get(1023_u64.wrapping_sub(bits >> 52) as usize)?;
        let (inverse, power) = self.places[(bits >> 47) as usize % PLACES];
        let part = f64::from_bits(bits << 12 >> 12 | 1023 << 52) * inverse - 1.0;
        let sum = self.series.iter().rev().fold(0.0, |sum, factor| (sum + factor) * part);
        Some(scale * power * (1.0 + sum))
    }
}

#[cfg(test)]
mod tests {
    use super::{DOUBT, Power};

    #[test]
    fn a_power_is_nearer_than_its_doubt() {
        for exponent in [2.4, 1.0 / 2.4] {
            let power = Power::new(exponent);
            for bits in (0.001_f32.to_bits()..=1.0_f32.to_bits()).step_by(251) {
                let value = f64::from(f32::from_bits(bits));
                let exact = value.powf(exponent);
                let near = power.near(value).unwrap_or(f64::NAN);
                assert!((near / exact - 1.0).abs() < DOUBT / 10.0, "{value} {near} {exact}");
                assert_eq!(power.of(value, |result| result), exact as f32);
            }
        }
    }
}
