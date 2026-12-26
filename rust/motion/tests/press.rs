mod common;

use common::assert_near;
use loom_motion::*;

fn ends(scale: f64, pressed: bool, is_down: bool, current: Option<f64>, still: bool) -> Option<[f64; 2]> {
    PressScale::new(scale, pressed, is_down, current, still).map(|change| [change.from, change.to])
}

#[test]
fn a_press_moves_for_the_time_of_its_spring() {
    let change = PressScale::new(0.95, true, false, None, false).unwrap();
    assert!(change.is_moving(0.0) && change.is_moving(PRESS_DURATION - 0.01));
    assert!(!change.is_moving(PRESS_DURATION));
    assert_near(change.value(0.0), 1.0, 1e-6);
    assert_near(change.value(PRESS_DURATION), 0.95, 1e-6);
    assert_eq!(press_remaining(PRESS_DURATION), 0.0);
    let still = PressScale::new(0.95, true, false, None, true).unwrap();
    assert!(!still.is_moving(0.0));
    assert_near(still.value(0.0), 0.95, 1e-6);
}

#[test]
fn a_fade_goes_from_one_opacity_to_the_other_or_is_there_at_once() {
    let down = PressFade { from: 1.0, to: 0.6, start: 10.0 };
    assert_near(down.duration(), fade_duration(true), 1e-9);
    assert!(down.is_running(10.02, false) && !down.is_running(10.02, true));
    assert_near(down.opacity(10.02, true), 0.6, 1e-9);
    assert!(down.opacity(10.025, false) > 0.6 && down.opacity(10.025, false) < 1.0);
    assert_near(down.opacity(10.0 + down.duration(), false), 0.6, 1e-9);
    let up = PressFade { from: 0.6, to: 1.0, start: 20.0 };
    assert_near(up.duration(), fade_duration(false), 1e-9);
    assert!(!up.is_running(20.0 + up.duration() + 0.001, false));
    assert_near(up.opacity(20.0 + up.duration() + 0.001, false), 1.0, 1e-9);
}

#[test]
fn a_wave_grows_and_fades_after_its_end() {
    let mut wave = RippleWave { reach: 100.0, start: 1.0, end: None };
    assert!(wave.is_moving(1.0));
    assert_near(wave.radius(1.0), 0.0, 1e-6);
    assert_near(wave.radius(1.0 + RIPPLE_GROWTH), 100.0, 1e-6);
    assert!(!wave.is_moving(1.0 + RIPPLE_GROWTH + 0.001));
    assert_near(wave.opacity(1.0 + RIPPLE_GROWTH), 1.0, 1e-6);
    wave.end = Some(2.0);
    assert!(wave.is_moving(2.0));
    assert_near(wave.opacity(2.0), 1.0, 1e-6);
    assert_near(wave.opacity(2.0 + RIPPLE_FADE / 2.0), 0.5, 1e-6);
    assert_near(wave.opacity(2.0 + RIPPLE_FADE), 0.0, 1e-6);
}

#[test]
fn a_scale_starts_only_on_a_change() {
    assert_eq!(ends(0.9, true, false, None, false), Some([1.0, 0.9]));
    assert_eq!(ends(0.9, false, true, None, false), Some([0.9, 1.0]));
    assert_eq!(ends(0.9, true, true, None, false), None);
    assert_eq!(ends(0.9, false, false, None, false), None);
}

#[test]
fn a_press_goes_on_from_the_scale_it_finds_and_can_be_still() {
    assert_eq!(ends(0.9, true, false, Some(0.95), false), Some([0.95, 0.9]));
    assert_eq!(ends(0.9, false, true, Some(0.95), false), Some([0.9, 1.0]));
    assert_eq!(ends(0.9, true, false, Some(0.95), true), Some([0.9, 0.9]));
    assert_eq!(ends(0.9, false, true, Some(0.95), true), Some([1.0, 1.0]));
}

#[test]
fn the_host_scales_around_the_whole_pixel_near_its_center() {
    let size = Size { width: 31.0, height: 28.0 };
    let press = PressScale::new(1.5, true, false, None, false).unwrap();
    let identity = PressTransform { scale: 1.0, tx: 0.0, ty: 0.0 };
    let cases = [
        ([0.0, 0.0], 1.0, [15.0, 14.0]),
        ([0.5, 0.5], 1.0, [-0.5, 0.0]),
        ([1.0, 0.0], 1.0, [-16.0, 14.0]),
        ([0.0, 0.0], 2.0, [15.5, 14.0]),
    ];
    for ([x, y], scale, still) in cases {
        let moved = PressTransform { scale: 1.5, tx: -still[0] / 2.0, ty: -still[1] / 2.0 };
        assert_eq!(press.transforms(size, Point { x, y }, scale), [identity, moved]);
    }
    let release = PressScale::new(1.5, false, true, None, false).unwrap();
    let [from, to] = release.transforms(size, Point::default(), 1.0);
    assert_eq!([to, from], press.transforms(size, Point::default(), 1.0));
}
