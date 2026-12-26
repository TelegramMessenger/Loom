mod common;

use common::{Json, assert_bits};
use loom_motion::{Momentum, MomentumInput};

struct Case {
    id: String,
    source: String,
    model: Momentum,
    duration: f64,
    destination: f64,
    milliseconds: Vec<f64>,
    positions: Vec<f64>,
    velocity_milliseconds: Vec<f64>,
    speeds: Vec<f64>,
    vectors: Vec<f64>,
    rubber_milliseconds: Vec<f64>,
    edge: Vec<f64>,
    positions_120: Vec<f64>,
}

fn cases() -> Vec<Case> {
    let numbers = |entry: &Json, name: &str| entry.find(name).map_or(Vec::new(), Json::numbers);
    let read = |entry: &Json| {
        let (inputs, scalars) = (entry.packed_numbers("inputs"), entry.packed_numbers("scalars"));
        Case {
            id: entry.get("id").text().into(),
            source: entry.get("source").text().into(),
            model: Momentum::new(MomentumInput {
                origin: inputs[0],
                velocity: inputs[1],
                document_origin: inputs[2],
                document_height: inputs[3],
                clip_height: inputs[4],
                constrained_min_origin: inputs[5],
                ..MomentumInput::default()
            }),
            duration: scalars[0],
            destination: scalars[1],
            milliseconds: numbers(entry, "ms"),
            positions: entry.packed_numbers("pos"),
            velocity_milliseconds: numbers(entry, "velMs"),
            speeds: entry.packed_numbers("speed"),
            vectors: entry.packed_numbers("vector"),
            rubber_milliseconds: numbers(entry, "rubberMs"),
            edge: entry.packed_numbers("edge"),
            positions_120: entry.packed_numbers("pos120"),
        }
    };
    Json::fixture("appkit-cates-momentum.json").get("cases").list().iter().map(read).collect()
}

fn model(origin: f64, velocity: f64, document_height: f64, clip_height: f64) -> Momentum {
    Momentum::new(MomentumInput { origin, velocity, document_height, clip_height, ..MomentumInput::default() })
}

fn matches(value: f64, expected: f64) -> bool {
    if cfg!(target_vendor = "apple") {
        return value == expected;
    }
    value == expected || (value - expected).abs() <= 1e-9 * expected.abs().max(f64::MIN_POSITIVE)
}

#[test]
fn the_fixture_covers_every_family() {
    let cases = cases();
    assert!(cases.len() >= 800);
    for source in ["live", "snapback", "pipeline", "probe"] {
        assert!(cases.iter().any(|case| case.source == source));
    }
    for part in ["halfPoint", "huge", "doc600/clip800", "overscrolledTop", "overscrolledBottom"] {
        assert!(cases.iter().any(|case| case.id.contains(part)), "{part}");
    }
}

#[test]
fn duration_and_destination_match_appkit() {
    for case in cases() {
        assert_eq!(case.model.destination(), case.destination, "{}", case.id);
        assert_eq!(case.model.duration_until_stop(), case.duration, "{}", case.id);
    }
}

#[test]
fn position_matches_appkit_at_every_sample() {
    for case in cases() {
        assert_eq!(case.milliseconds.len(), case.positions.len());
        for (milliseconds, expected) in case.milliseconds.iter().zip(&case.positions) {
            assert_eq!(case.model.moving_position(milliseconds / 1000.0), *expected, "{} {milliseconds}", case.id);
        }
        for (index, expected) in case.positions_120.iter().enumerate() {
            assert_eq!(case.model.moving_position(index as f64 / 120.0), *expected, "{} {index}", case.id);
        }
    }
}

#[test]
fn edge_times_match_appkit() {
    for case in cases() {
        for [time, position, speed] in case.edge.as_chunks().0 {
            assert_eq!(case.model.moving_position(*time), *position, "{}", case.id);
            assert!(matches(case.model.speed(*time), *speed), "{}", case.id);
        }
    }
}

#[test]
fn speed_and_velocity_match_appkit() {
    for case in cases() {
        for (index, milliseconds) in case.velocity_milliseconds.iter().enumerate() {
            let time = milliseconds / 1000.0;
            assert!(matches(case.model.speed(time), case.speeds[index]), "{} {milliseconds}", case.id);
            assert!(matches(case.model.velocity(time), case.vectors[index]), "{} {milliseconds}", case.id);
        }
    }
}

#[test]
fn rubber_banding_runs_match_appkit() {
    for case in cases().iter().filter(|case| case.source != "probe") {
        for milliseconds in &case.milliseconds {
            let is_banding = case.model.is_rubber_banding(milliseconds / 1000.0);
            assert_eq!(is_banding, case.rubber_milliseconds.contains(milliseconds), "{} {milliseconds}", case.id);
        }
    }
}

#[test]
fn after_the_duration_the_destination_is_shown() {
    for case in cases() {
        let (duration, destination) = (case.model.duration_until_stop(), case.model.destination());
        for later in [0.0, 0.001, 10.0] {
            assert_eq!(case.model.position(duration + later), destination, "{}", case.id);
        }
        for (milliseconds, shown) in case.milliseconds.iter().zip(&case.positions) {
            let time = milliseconds / 1000.0;
            assert_eq!(case.model.position(time), if time < duration { *shown } else { destination }, "{}", case.id);
        }
    }
}

#[test]
fn a_start_past_the_far_edge_jumps_like_appkit() {
    let model = model(-10.0, 900.0, 500.0, 400.0);
    assert_eq!(model.moving_position(0.0), 90.0);
    assert_eq!((model.destination(), model.duration_until_stop()), (100.0, 0.4453125));
}

#[test]
fn the_limit_of_two_seconds_changes_the_curve() {
    let model = model(0.0, 40_000.0, 200_000.0, 400.0);
    assert_eq!((model.destination(), model.duration_until_stop()), (21_543.0, 2.1542999999999997));
    assert!(model.input().deceleration_rate > 1000.0);
}

#[test]
fn the_limit_of_two_seconds_raises_the_velocity_when_rounding_adds_a_point() {
    let model = model(10_704.125, 32_039.571439637606, 200_000.0, 400.0);
    assert_eq!((model.destination(), model.duration_until_stop()), (26_731.125, 2.0008432165894368));
    assert_eq!((model.input().velocity, model.input().deceleration_rate), (32_040.30404186785, 0.0));
}

#[test]
fn a_clip_without_height_matches_appkit() {
    let at_start = model(0.0, 0.0, 50.0, 0.0);
    assert_eq!((at_start.duration_until_stop(), at_start.destination()), (0.0, 0.0));
    assert!(!at_start.is_rubber_banding(0.0));

    let inside = model(400.0, 1.0, 2000.0, 0.0);
    assert_eq!((inside.duration_until_stop(), inside.destination()), (0.64453125, 2000.0));
    assert_eq!(inside.elastic_offset(), -1600.0);

    let empty = Momentum::new(MomentumInput { constrained_min_origin: 30.0, ..MomentumInput::default() });
    assert_eq!((empty.duration_until_stop(), empty.destination()), (0.322265625, 30.0));
    assert_eq!(empty.elastic_offset(), -30.0);
}

#[test]
fn a_document_as_high_as_its_clip_uses_the_clip() {
    let model = model(0.0, 900.0, 300.00005, 300.0);
    assert_eq!(model.duration_until_stop(), 0.439453125);
    assert_bits(model.destination(), 0.0, "destination");
    assert_eq!(model.duration_until_rubber_band(), Some(0.0));
}

#[test]
fn the_snap_distance_decides_the_sign_of_zero() {
    assert_bits(model(0.0, 4.728, 2000.0, 400.0).destination(), 0.0, "snapped");
    assert_bits(model(0.0, 4.729, 2000.0, 400.0).destination(), -0.0, "not snapped");
}

#[test]
fn a_resting_model_stops_at_once() {
    let model = model(300.0, 0.0, 2000.0, 400.0);
    assert_eq!((model.duration_until_stop(), model.destination(), model.position(0.0)), (0.0, 300.0, 300.0));
    assert!(!model.is_rubber_banding(0.0));
}
