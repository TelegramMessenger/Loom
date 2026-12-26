use crate::SAMPLE_RATE;

const SWIFT_PI: f32 = f32::from_bits(1078530010);
const MIN_DISTANCE: f32 = 1e-4;
const MIN_AXIS_LENGTH: f32 = 1e-6;
const HEAD_FRAMES: f32 = 0.0875 / 343.0 * SAMPLE_RATE as f32;
const LEAD_FRAMES: f32 = 14.0;
const LEAST_SHADOW: f32 = 0.1;
const DARKEST_ANGLE: f32 = 150.0 * SWIFT_PI / 180.0;
const REAR_LOSS: f32 = 0.5;

#[derive(Clone, Copy, Debug)]
pub struct Listener {
    pub position: [f32; 3],
    pub forward: [f32; 3],
    pub up: [f32; 3],
}

impl Default for Listener {
    fn default() -> Self {
        Self {
            position: [0.0; 3],
            forward: [0.0, 0.0, -1.0],
            up: [0.0, 1.0, 0.0],
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Placement {
    pub pan: f32,
    pub attenuation: f32,
}

impl Placement {
    pub fn new(pan: f32, offset: Option<[f32; 3]>, range: f32, rolloff: f32) -> Self {
        let Some([x, y, _]) = offset.filter(|_| range > 0.0) else {
            return Self {
                pan,
                attenuation: 1.0,
            };
        };
        let pan = (pan + x / (range * 0.5)).clamp(-1.0, 1.0);
        let distance = (x * x + y * y).sqrt();
        let nearness = (1.0 - distance / range).clamp(0.0, 1.0);
        let smoothed = nearness * nearness * (3.0 - 2.0 * nearness);
        let attenuation = if rolloff != 1.0 && rolloff > 0.0 {
            smoothed.powf(rolloff)
        } else {
            smoothed
        };
        Self { pan, attenuation }
    }

    pub fn point(&self, listener: &Listener) -> [f32; 3] {
        let right = normalize(cross(listener.forward, listener.up));
        let forward = normalize(listener.forward);
        let angle = self.pan * SWIFT_PI / 2.0;
        let (sin, cos) = (angle.sin(), angle.cos());
        std::array::from_fn(|index| {
            listener.position[index] + right[index] * sin + forward[index] * cos
        })
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Bearing {
    pub left: [f32; 2],
    pub right: [f32; 2],
    pub rear: f32,
    pub gain: f32,
}

impl Listener {
    pub(crate) fn gains(&self, position: [f32; 3], maximum: f32, rolloff: f32) -> [f32; 2] {
        let offset = self.offset(position);
        let distance = length(offset);
        if distance <= MIN_DISTANCE || distance.is_nan() {
            return equal_power(0.0);
        }
        let right = cross(self.forward, self.up);
        let axis_length = length(right);
        let side = if axis_length > MIN_AXIS_LENGTH {
            dot(offset, right) / (distance * axis_length)
        } else {
            0.0
        };
        let falloff = falloff(distance, maximum, rolloff);
        equal_power(side).map(|channel| channel / falloff)
    }

    pub(crate) fn bearing(&self, position: [f32; 3], maximum: f32, rolloff: f32) -> Bearing {
        let offset = self.offset(position);
        let [x, y, z] = offset.map(f32::abs);
        let reach = swift_max(swift_max(x, y), z);
        let is_placed = offset.iter().all(|value| value.is_finite()) && reach > 0.0;
        let (heading, distance) = if is_placed {
            let scaled = offset.map(|value| value / reach);
            let scaled_length = length(scaled);
            let distance = reach * scaled_length;
            let heading = if distance > MIN_DISTANCE {
                scaled.map(|value| value / scaled_length)
            } else {
                [0.0; 3]
            };
            (heading, distance)
        } else {
            (
                [0.0; 3],
                if reach.is_infinite() {
                    f32::INFINITY
                } else {
                    0.0
                },
            )
        };
        let side = share(heading, cross(self.forward, self.up));
        let ahead = share(heading, self.forward);
        let gain = equal_power(0.0)[0] / falloff(distance, maximum, rolloff);

        Bearing {
            left: ear((-side).acos()),
            right: ear(side.acos()),
            rear: 1.0 - REAR_LOSS * 0.0_f32.max(-ahead),
            gain: if gain.is_finite() { gain } else { 0.0 },
        }
    }

    fn offset(&self, position: [f32; 3]) -> [f32; 3] {
        std::array::from_fn(|index| position[index] - self.position[index])
    }
}

pub(crate) fn balance(pan: f32) -> [f32; 2] {
    [1.0_f32.min(1.0 - pan), 1.0_f32.min(1.0 + pan)]
}

fn equal_power(side: f32) -> [f32; 2] {
    let angle = ((-1.0_f32).max(side).min(1.0) + 1.0) * SWIFT_PI / 4.0;
    [angle.cos(), angle.sin()]
}

fn falloff(distance: f32, maximum: f32, rolloff: f32) -> f32 {
    let reach = swift_max(distance, 1.0).min(1.0_f32.max(maximum));
    1.0 + rolloff * (reach - 1.0)
}

fn swift_max(first: f32, second: f32) -> f32 {
    if first <= second { second } else { first }
}

fn share(heading: [f32; 3], axis: [f32; 3]) -> f32 {
    let axis_length = length(axis);
    if axis_length > MIN_AXIS_LENGTH && axis_length.is_finite() {
        (-1.0_f32).max(dot(heading, axis) / axis_length).min(1.0)
    } else {
        0.0
    }
}

fn ear(angle: f32) -> [f32; 2] {
    let half_pi = SWIFT_PI / 2.0;
    let path = if angle < half_pi {
        -angle.cos()
    } else {
        angle - half_pi
    };
    let middle = 1.0 + LEAST_SHADOW / 2.0;
    let swing = 1.0 - LEAST_SHADOW / 2.0;
    [
        LEAD_FRAMES + HEAD_FRAMES * path,
        middle + swing * (angle / DARKEST_ANGLE * SWIFT_PI).cos(),
    ]
}

fn dot([ax, ay, az]: [f32; 3], [bx, by, bz]: [f32; 3]) -> f32 {
    ax * bx + ay * by + az * bz
}

fn cross([ax, ay, az]: [f32; 3], [bx, by, bz]: [f32; 3]) -> [f32; 3] {
    [ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx]
}

fn length(vector: [f32; 3]) -> f32 {
    dot(vector, vector).sqrt()
}

fn normalize(vector: [f32; 3]) -> [f32; 3] {
    let length = length(vector);
    vector.map(|component| component / length)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(actual: f32, expected: f32) {
        assert!((actual - expected).abs() < 1e-6, "{actual} != {expected}");
    }

    #[test]
    fn placement_uses_xy_distance_and_applies_rolloff() {
        let placement = Placement::new(0.75, Some([3.0, 4.0, 100.0]), 10.0, 2.0);
        assert_eq!(placement.pan, 1.0);
        assert_eq!(placement.attenuation, 0.25);
        assert_eq!(
            Placement::new(0.0, Some([3.0, 4.0, 0.0]), 10.0, 0.0).attenuation,
            0.5
        );
        assert_eq!(Placement::new(2.0, None, 10.0, 2.0).pan, 2.0);
        assert_eq!(
            Placement::new(0.0, Some([3.0, 4.0, 0.0]), 0.0, 2.0).attenuation,
            1.0
        );
    }

    #[test]
    fn point_uses_listener_position_and_orientation() {
        let listener = Listener {
            position: [2.0, 3.0, 4.0],
            forward: [3.0, 0.0, 0.0],
            up: [0.0, 2.0, 0.0],
        };
        assert_eq!(
            Placement::new(0.0, None, 0.0, 1.0).point(&listener),
            [3.0, 3.0, 4.0]
        );
        let point = Placement::new(1.0, None, 0.0, 1.0).point(&listener);
        for (actual, expected) in point.into_iter().zip([2.0, 3.0, 5.0]) {
            close(actual, expected);
        }
    }

    #[test]
    fn stereo_gains_preserve_balance_pan_and_falloff() {
        assert_eq!(balance(-0.5), [1.0, 0.5]);
        assert_eq!(balance(0.5), [0.5, 1.0]);
        assert_eq!(balance(2.0), [-1.0, 1.0]);
        let listener = Listener::default();
        let center = equal_power(0.0);
        close(center[0], std::f32::consts::FRAC_1_SQRT_2);
        close(center[1], std::f32::consts::FRAC_1_SQRT_2);
        assert_eq!(listener.gains([1e-5, 0.0, 0.0], 60.0, 1.0), center);
        assert_eq!(listener.gains([-4.0, 0.0, 0.0], 2.0, 2.0), [1.0 / 3.0, 0.0]);
        let right = listener.gains([4.0, 0.0, 0.0], 2.0, 2.0);
        assert!(right[0] > 0.0);
        close(right[0], 0.0);
        close(right[1], 1.0 / 3.0);
    }

    #[test]
    fn bearing_accounts_for_ear_distance_and_rear_loss() {
        let listener = Listener::default();
        let left = listener.bearing([-2.0, 0.0, 0.0], 60.0, 1.0);
        let right = listener.bearing([2.0, 0.0, 0.0], 60.0, 1.0);
        assert_eq!(left.left, right.right);
        assert_eq!(left.right, right.left);
        assert!(left.left[0] < left.right[0]);
        assert!(left.left[1] > left.right[1]);
        close(left.gain, std::f32::consts::FRAC_1_SQRT_2 / 2.0);
        let behind = listener.bearing([0.0, 0.0, 2.0], 60.0, 1.0);
        assert_eq!(behind.left, behind.right);
        assert_eq!(behind.rear, 0.5);
        assert_eq!(listener.bearing([0.0, 0.0, -2.0], 60.0, 1.0).rear, 1.0);
    }

    #[test]
    fn bearing_preserves_heading_for_large_offsets_and_handles_nonfinite_inputs() {
        let listener = Listener::default();
        let large = listener.bearing([f32::MAX, 0.0, f32::MAX], 4.0, 1.0);
        assert!(large.right[0] < large.left[0]);
        assert!(large.rear < 1.0);
        let infinite = listener.bearing([f32::INFINITY, 0.0, 0.0], 4.0, 1.0);
        assert_eq!(infinite.left, infinite.right);
        assert_eq!(infinite.rear, 1.0);
        assert_eq!(infinite.gain, large.gain);
        assert_eq!(
            listener
                .bearing([f32::NAN, f32::INFINITY, 0.0], 4.0, 1.0)
                .gain,
            equal_power(0.0)[0]
        );
        assert_eq!(listener.bearing([0.0; 3], 4.0, f32::INFINITY).gain, 0.0);
    }
}
