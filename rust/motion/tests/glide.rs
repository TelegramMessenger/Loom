use loom_motion::*;

fn edges(furthest: f64, bounces: bool) -> Edges {
    Edges { furthest, length: 600.0, bounces_at_start: bounces, bounces_at_end: bounces }
}

fn plan(velocity: f64, furthest: f64, bounces: bool) -> GlidePlan {
    GlidePlan::new(10.0, 500.0, velocity, edges(furthest, bounces), 2.0, None)
}

fn moments(plan: &GlidePlan, rate: f64) -> impl Iterator<Item = f64> {
    let finish = plan.finish();
    (0..).map(move |frame| 10.0 + f64::from(frame) / rate).take_while(move |time| *time <= finish)
}

#[test]
fn a_glide_moves_one_way_and_rests() {
    let plan = plan(3000.0, 100_000.0, false);
    assert!((plan.offset(10.0) - 500.0).abs() < 0.001);
    let offsets: Vec<f64> = moments(&plan, 60.0).map(|time| plan.offset(time)).collect();
    assert!(offsets.len() > 10 && offsets.is_sorted());
    assert_eq!((plan.offset(plan.finish()), plan.speed(plan.finish())), (plan.rest(), 0.0));
}

#[test]
fn a_stiff_edge_stops_the_glide() {
    let stopped = plan(6000.0, 700.0, false);
    assert_eq!(stopped.rest(), 700.0);
    assert!(stopped.offset(stopped.finish() - 0.001) <= 700.0);
    assert!(stopped.finish() < plan(6000.0, 100_000.0, false).finish());
}

#[test]
fn a_bouncing_edge_overshoots_and_returns() {
    let plan = plan(6000.0, 700.0, true);
    assert!(moments(&plan, 120.0).any(|time| plan.offset(time) > 700.0));
    assert_eq!(plan.rest(), 700.0);
    assert!(plan.is_bouncing(plan.finish()));
}

#[test]
fn sampled_keys_replay_the_plan() {
    let plan = plan(3000.0, 100_000.0, false);
    let mut samples = GlideSamples::default();
    plan.samples(10.0, None, &mut samples);
    let GlideSamples { times, offsets } = &samples;
    assert_eq!((times[0], times[times.len() - 1]), (10.0, plan.finish()));
    assert_eq!(offsets[offsets.len() - 1], plan.rest());
    assert!(times.windows(2).all(|pair| pair[0] < pair[1]));
    for index in 1..=20 {
        let time = plan.frames().frame(f64::from(index));
        let key = times.iter().rposition(|key| *key <= time).unwrap();
        assert!((offsets[key] - plan.offset(time)).abs() < 0.001);
    }
}

#[test]
fn momentum_overshoots_the_edge_and_returns() {
    let track = Edges { furthest: 1000.0, length: 400.0, bounces_at_start: true, bounces_at_end: true };
    let plan = GlidePlan::new(0.0, 1000.0, 3000.0, track, 1.0, None);
    let offsets: Vec<f64> = (1..=120).map(|frame| plan.offset(f64::from(frame) / 60.0)).collect();
    let peak = offsets.iter().copied().fold(0.0, f64::max);
    assert!((peak - (1000.0 + 0.31 * 3000.0 / 12.5 * (-1_f64).exp())).abs() <= 1.5);
    assert_eq!(offsets[119], 1000.0);
}

#[test]
fn the_time_of_a_place_is_the_time_when_the_glide_is_there() {
    let plan = plan(3000.0, 100_000.0, false);
    let half = (plan.anchor() + plan.rest()) / 2.0;
    let time = plan.time_reaching(half);
    assert!(time > 10.0 && time < plan.finish());
    assert!((plan.offset(time) - half).abs() <= 1.0);
    assert_eq!(plan.time_reaching(400.0), 10.0);
    assert_eq!(plan.time_reaching(plan.rest() + 1.0), f64::INFINITY);
}

#[test]
fn a_moved_glide_keeps_its_course() {
    let first = plan(3000.0, 100_000.0, false);
    let moved = first.translated(300.0, 100_300.0);
    assert_eq!(moved.finish(), first.finish());
    assert_eq!(moved.rest(), first.rest() + 300.0);
    for time in moments(&first, 120.0) {
        assert_eq!(moved.offset(time), first.offset(time) + 300.0);
    }
}

#[test]
fn broken_frame_periods_become_a_sixtieth() {
    for period in [0.0, -1.0, f64::NAN, f64::INFINITY] {
        assert_eq!(GlideFrames::new(3.0, period).period(), 1.0 / 60.0);
    }
    assert_eq!(GlideFrames::new(3.0, 0.5).frame(4.0), 5.0);
    assert_eq!(GlideFrames::new(3.0, 0.5).nearest_index(5.2), 4.0);
}
