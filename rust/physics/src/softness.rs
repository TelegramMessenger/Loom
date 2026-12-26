#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ContactSoftness {
    pub bias_rate: f32,
    pub mass_scale: f32,
    pub impulse_scale: f32,
}

impl Default for ContactSoftness {
    #[inline(always)]
    fn default() -> Self {
        Self::RIGID
    }
}

impl ContactSoftness {
    pub const RIGID: Self = Self {
        bias_rate: 0.0,
        mass_scale: 1.0,
        impulse_scale: 0.0,
    };

    #[inline(always)]
    pub const fn new(bias_rate: f32, mass_scale: f32, impulse_scale: f32) -> Self {
        Self {
            bias_rate,
            mass_scale,
            impulse_scale,
        }
    }

    #[inline(always)]
    pub fn from_frequency(hertz: f32, zeta: f32, h: f32) -> Self {
        if hertz == 0.0 {
            return Self::RIGID;
        }
        let omega = 2.0 * core::f32::consts::PI * hertz;
        let a1 = 2.0 * zeta + h * omega;
        let a2 = h * omega * a1;
        let a3 = 1.0 / (1.0 + a2);
        Self::new(omega / a1, a2 * a3, a3)
    }
}
