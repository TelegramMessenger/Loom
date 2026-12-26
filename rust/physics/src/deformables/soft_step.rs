pub struct SoftStep;

impl SoftStep {
    pub const INTERVAL: f32 = 1.0 / 240.0;

    #[inline(always)]
    pub fn gas_compliance(current: f32, rest: f32, floor: f32, compressibility: f32) -> f32 {
        if current < floor {
            0.0
        } else {
            compressibility / (current / rest).max(0.1)
        }
    }
}
