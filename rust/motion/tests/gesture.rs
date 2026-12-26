mod common;

use common::{Json, assert_bits, assert_near};
use loom_motion::*;

const FRAME: f64 = 1.0 / 120.0;

fn mode(case: &Json) -> AxisMode {
    AxisMode::from_number(case.get("predominantAxisMode").number() as i64).unwrap()
}

fn assert_pair(values: [f64; 2], expected: &Json, place: &str) {
    let expected = expected.pair();
    assert_bits(values[0], expected[0], place);
    assert_bits(values[1], expected[1], place);
}

fn reported(delta: [f64; 2]) -> [f64; 2] {
    delta.map(|part| part + 0.0)
}

fn event(delta: f64, timestamp: f64, phase: Phase) -> ScrollEvent {
    ScrollEvent::new([0.0, delta], timestamp, phase)
}

fn momentum(delta: f64, timestamp: f64, phase: Phase) -> ScrollEvent {
    ScrollEvent { momentum_phase: phase, ..event(delta, timestamp, Phase::NONE) }
}

fn velocity(timestamp: f64) -> GestureVelocity {
    GestureVelocity::new([0.0, 0.0], timestamp, AxisMode::PerEvent)
}

fn trackpad(origin: f64) -> TrackpadGesture {
    TrackpadGesture::new(velocity(100.0), RubberBand::new(BandGeometry::new(2000.0, 400.0), origin))
}

#[test]
fn the_wheel_monitor_matches_appkit() {
    let fixture = Json::fixture("appkit-gesture.json");
    let cases = fixture.get("gestureWheel").get("cases").list();
    assert!(!cases.is_empty());
    for case in cases {
        let id = case.get("id").text();
        let first = reported(case.get("initDelta").pair());
        let mut monitor = GestureVelocity::new(first, case.get("initTimestamp").number(), mode(case));
        assert_pair(monitor.velocity(), case.get("velocityAfterInit"), id);
        assert_pair(monitor.pending(), case.get("deltaAfterInit"), id);
        assert_pair(monitor.consume().delta, case.get("consumedAfterInit"), id);
        for event in case.get("events").list() {
            let phase = Phase(event.get("phase").number() as u64);
            let delta = event.get("scrollingDelta").pair();
            monitor.monitor(&ScrollEvent::new(delta, event.get("timestamp").number(), phase));
            assert_pair(monitor.velocity(), event.get("velocity"), id);
            let consumed = monitor.consume();
            assert_pair(consumed.delta, event.get("consumedDelta"), id);
            assert_pair(consumed.velocity, event.get("consumedVelocity"), id);
        }
    }
}

#[test]
fn the_axis_filter_matches_appkit() {
    let fixture = Json::fixture("appkit-gesture.json");
    let cases = fixture.get("axisFilter").get("cases").list();
    assert!(!cases.is_empty());
    for case in cases {
        let id = case.get("id").text();
        let mut filter = AxisFilter::new(mode(case));
        for event in case.get("events").list() {
            let output = filter.filter(event.get("delta").pair(), event.get("timestamp").number());
            assert_pair(output, event.get("outputDelta"), id);
            assert_pair(filter.velocity(), event.get("velocity"), id);
        }
    }
}

#[test]
fn old_filters_are_reset_like_appkit() {
    let fixture = Json::fixture("appkit-gesture.json");
    let axis = fixture.get("axisFilter");
    let source = axis.get("cases").list().iter().find(|case| case.get("id").text() == "verticalNoisyX/mode3");
    let events = source.unwrap().get("events").list();
    let probes = axis.get("resetIfOutOfDateProbes").list();
    assert!(!probes.is_empty());
    for probe in probes {
        let mut filter = AxisFilter::new(mode(probe));
        for event in events {
            filter.filter(event.get("delta").pair(), event.get("timestamp").number());
        }
        let time = events[events.len() - 1].get("timestamp").number() + probe.get("gapSeconds").number();
        assert_eq!(filter.reset_if_out_of_date(time), probe.get("resetIfOutOfDateReturned").flag());
        filter.filter([0.0, 0.0], time);
        assert_pair(filter.velocity(), probe.get("velocityOfZeroDeltaAtLastPlusGapAfterCheck"), "probe");
    }
}

#[test]
fn the_trackpad_matches_appkit_tick_by_tick() {
    let fixture = Json::fixture("appkit-gesture.json");
    let cases = fixture.get("trackpadPipeline").get("cases").list();
    assert!(!cases.is_empty());
    for case in cases {
        let (id, setup) = (case.get("id").text(), case.get("setup"));
        let frame = setup.get("documentFrame").numbers();
        let clip_height = setup.get("clippingSize").pair()[1];
        let geometry = BandGeometry { document_origin: frame[1], ..BandGeometry::new(frame[3], clip_height) };
        let first = reported(setup.get("initDelta").pair());
        let monitor = GestureVelocity::new(first, setup.get("initTimestamp").number(), AxisMode::PerEvent);
        let mut pipeline = TrackpadGesture::new(monitor, RubberBand::new(geometry, setup.get("startOrigin").pair()[1]));
        for expected in case.get("ticks").list() {
            if let Some(delta) = expected.find("eventScrollingDelta") {
                let phase = Phase(expected.get("eventPhase").number() as u64);
                let timestamp = expected.get("eventTimestamp").number();
                pipeline.receive(&ScrollEvent::new(delta.pair(), timestamp, phase));
            }
            let tick = pipeline.synchronize();
            assert_pair(tick.consumed.delta, expected.get("consumedDelta"), id);
            assert_pair(tick.consumed.velocity, expected.get("monitorVelocity"), id);
            assert_bits(tick.filtered_delta, expected.get("filteredDeltaThisTick").pair()[1], id);
            assert_bits(tick.filtered_velocity, expected.get("filteredVelocity").pair()[1], id);
            assert_bits(tick.origin, expected.get("canonicalOrigin").pair()[1], id);
            assert_bits(tick.release_velocity, expected.get("sharedVelocity").pair()[1], id);
            assert_eq!(tick.is_stretched, expected.get("isStretched").flag(), "{id}");
        }
        let momentum = case.get("momentum");
        assert_bits(pipeline.origin(), momentum.get("initialOrigin").pair()[1], id);
        assert_bits(pipeline.release_velocity(), momentum.get("initialVelocity").pair()[1], id);
    }
}

#[test]
fn the_velocity_filter_weighs_resets_and_ages() {
    let mut filter = VelocityFilter::default();
    assert_eq!(filter.velocity(), 0.0);
    let steps = [
        (2.0, 10.0, 0.0),
        (2.0, 10.0005, 0.0),
        (2.0, 10.01, 200.0),
        (4.0, 10.02, 200.0 * (1.0 - 0.8) + 0.8 * 400.0),
        (-1.0, 10.03, -100.0),
        (-1.0, 10.231, 0.0),
    ];
    for (delta, time, expected) in steps {
        filter.add(delta, time);
        assert_near(filter.velocity(), expected, 1e-9);
    }
    assert!(!filter.is_out_of_date(10.231));
    assert!(filter.is_out_of_date(10.4311));
}

#[test]
fn a_finger_that_may_begin_resets_the_velocity_and_adds_its_delta() {
    let mut monitor = velocity(100.0);
    for index in 1..=5 {
        monitor.monitor(&event(3.0, 100.0 + f64::from(index) / 120.0, Phase::CHANGED));
    }
    assert!(monitor.velocity()[1] > 0.0);
    monitor.monitor(&ScrollEvent::new([5.0, 1.0], 100.1, Phase::MAY_BEGIN));
    assert_eq!(monitor.velocity(), [0.0, 0.0]);
    assert_eq!(monitor.consume().delta, [5.0, 16.0]);
}

#[test]
fn an_ended_event_keeps_the_velocity_unless_it_is_old() {
    let run = |gap: f64| {
        let mut monitor = velocity(100.0);
        for index in 1..=10 {
            monitor.monitor(&event(3.0, 100.0 + f64::from(index) / 120.0, Phase::CHANGED));
        }
        monitor.monitor(&event(2.0, 100.0 + 10.0 / 120.0 + gap, Phase::ENDED));
        monitor.velocity()[1]
    };
    assert!(run(0.1) > 0.0);
    assert_eq!(run(0.2001), 0.0);
}

#[test]
fn the_unaccelerated_delta_is_used_only_on_request() {
    let mut monitor = velocity(100.0);
    let event = ScrollEvent { unaccelerated: [0.0, 4.0], ..event(10.0, 100.01, Phase::CHANGED) };
    monitor.monitor(&event);
    assert_eq!(monitor.consume().delta[1], 10.0);
    monitor.uses_unaccelerated_delta = true;
    monitor.monitor(&event);
    assert_eq!(monitor.consume().delta[1], 4.0);
}

#[test]
fn the_trackpad_uses_the_unaccelerated_delta_after_a_stretched_tick() {
    let mut pipeline = trackpad(0.0);
    let mut was_stretched = false;
    for index in 1..=60 {
        let time = 100.0 + f64::from(index) / 120.0;
        pipeline.receive(&ScrollEvent { unaccelerated: [0.0, 5.0], ..event(10.0, time, Phase::CHANGED) });
        let expected = if pipeline.is_stretched() { 5.0 } else { 10.0 };
        let tick = pipeline.synchronize();
        assert_eq!(tick.consumed.delta[1], expected);
        assert_eq!(pipeline.monitor().uses_unaccelerated_delta, tick.is_stretched);
        was_stretched |= tick.is_stretched;
    }
    assert!(was_stretched);
}

#[test]
fn the_release_velocity_is_zero_after_a_still_finger() {
    let mut pipeline = trackpad(800.0);
    for index in 1..=10 {
        pipeline.receive(&event(3.0, 100.0 + f64::from(index) / 120.0, Phase::CHANGED));
        pipeline.synchronize();
    }
    let velocity = pipeline.release_velocity();
    assert!(velocity < 0.0);
    pipeline.synchronize();
    assert_eq!(pipeline.release_velocity(), velocity);
    pipeline.receive(&event(0.0, 100.0 + 10.0 / 120.0 + 0.25, Phase::ENDED));
    pipeline.synchronize();
    assert_eq!(pipeline.lift(), (pipeline.origin(), 0.0));
}

#[test]
fn only_fingers_mark_a_delta_as_accelerated() {
    let mut monitor = velocity(100.0);
    let counted = |count: i64, time: f64| ScrollEvent { scroll_count: count, ..event(3.0, time, Phase::CHANGED) };
    assert!(!monitor.delta_is_accelerated());
    monitor.monitor(&counted(2, 100.01));
    assert!(!monitor.delta_is_accelerated());
    monitor.monitor(&counted(3, 100.02));
    assert!(monitor.delta_is_accelerated());
    monitor.monitor(&momentum(3.0, 100.03, Phase::CHANGED));
    assert!(monitor.delta_is_accelerated());
}

#[test]
fn the_end_of_the_system_momentum_freezes_a_glide() {
    let after = |scroll_count: i64, delta: f64| {
        let mut monitor = velocity(100.0);
        for index in 1..=5 {
            let time = 100.0 + f64::from(index) * FRAME;
            monitor.monitor(&ScrollEvent { scroll_count, ..event(10.0, time, Phase::CHANGED) });
        }
        for index in 6..=20 {
            monitor.monitor(&momentum(delta, 100.0 + f64::from(index) * FRAME, Phase::CHANGED));
        }
        monitor.monitor(&momentum(0.0, 100.0 + 21.0 * FRAME, Phase::ENDED));
        monitor
    };
    assert!(after(0, 0.1).momentum_end_freezes_glide(false));
    assert!(!after(0, 0.1).momentum_end_freezes_glide(true));
    assert!(!after(3, 0.1).momentum_end_freezes_glide(false));
    assert!(after(3, 5.0).momentum_end_freezes_glide(false));
}

#[test]
fn the_limits_of_the_velocity_filter_belong_to_it() {
    let velocity = |samples: [(f64, f64); 2]| {
        let mut filter = VelocityFilter::default();
        for (delta, time) in samples {
            filter.add(delta, time);
        }
        filter.velocity()
    };
    assert_bits(velocity([(1.0, 0.002), (1.0, 0.004)]), 500.0, "2 ms");
    assert_bits(velocity([(1.0, 0.0025), (1.0, 0.005)]), 400.0, "2.5 ms");
    assert_bits(velocity([(1.0, 0.002), (1.0, 0.0039999)]), 0.0, "less than 2 ms");
    assert_bits(velocity([(1.0, 0.102), (1.0, 0.302)]), 5.0, "200 ms");
    let mut old = VelocityFilter::default();
    old.add(1.0, 0.102);
    assert!(!old.reset_if_out_of_date(0.302));
    assert!(old.reset_if_out_of_date(0.3020001));
}

#[test]
fn the_last_momentum_event_is_added_without_a_filter() {
    let mut monitor = velocity(0.25);
    let events = [
        event(10.0, 0.5, Phase::BEGAN),
        event(10.0, 0.5078125, Phase::CHANGED),
        event(10.0, 0.515625, Phase::CHANGED),
        momentum(6.0, 0.5234375, Phase::BEGAN),
        momentum(4.0, 0.53125, Phase::CHANGED),
        momentum(3.0, 0.5390625, Phase::ENDED),
    ];
    for event in &events {
        monitor.monitor(event);
    }
    let ended = monitor.consume();
    assert_bits(ended.delta[1], 43.0, "ended");
    assert_bits(ended.velocity[1], f64::from_bits(0x4082_3d70_a3d7_0a3d), "ended");
    monitor.monitor(&momentum(2.0, 0.75, Phase::ENDED));
    let old = monitor.consume();
    assert_bits(old.delta[1], 2.0, "old");
    assert_bits(old.velocity[1], 0.0, "old");
}

#[test]
fn an_accelerated_glide_freezes_from_70_points_a_second() {
    let after = |delta: f64, scroll_count: i64| {
        let mut monitor = velocity(0.25);
        monitor.monitor(&ScrollEvent { scroll_count, ..event(1.0, 0.5, Phase::BEGAN) });
        monitor.monitor(&ScrollEvent { scroll_count, ..event(delta, 0.625, Phase::CHANGED) });
        monitor
    };
    assert_eq!(after(8.75, 3).velocity()[1], 70.0);
    assert!(after(8.75, 3).momentum_end_freezes_glide(false));
    assert!(after(8.749, 3).velocity()[1] < 70.0);
    assert!(!after(8.749, 3).momentum_end_freezes_glide(false));
    assert!(after(-8.75, 3).momentum_end_freezes_glide(false));
    assert_eq!(after(0.0, 2).velocity()[1], 0.0);
    assert!(after(0.0, 2).momentum_end_freezes_glide(false));
}

#[test]
fn the_trackpad_judges_the_stretch_at_the_shown_place() {
    let mut pipeline = trackpad(1590.0);
    pipeline.synchronize();
    for (delta, time) in [(-30.0, 100.01), (-4.0, 100.02)] {
        pipeline.receive(&event(delta, time, Phase::CHANGED));
        pipeline.synchronize();
    }
    assert_eq!(pipeline.origin(), 1624.0);
    assert!(!pipeline.is_stretched());
    for (origin, freezes) in [(1624.0, false), (1600.5, false), (1600.25, true), (1500.0, true), (-3.0, false)] {
        assert_eq!(pipeline.momentum_end_freezes_glide(origin), freezes, "{origin}");
    }
}
