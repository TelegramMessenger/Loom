use loom_motion::*;

const LATER: [f64; 4] = [0.0, 1.0 / 120.0, 1.0, 1e6];

#[test]
fn a_swipe_that_ended_does_not_move_again() {
    for rate in [60.0, 120.0] {
        let mut motion = SwipeMotion::default();
        motion.configure(SwipeParameters { width: 400.0, count: 3, ..SwipeParameters::default() });
        motion.begin(0.0);
        motion.change(90.0, 400.0, f64::MAX, false);
        motion.end(90.0, 400.0, false, true);
        let frames = (0..1000).position(|_| {
            motion.advance(1.0 / rate);
            motion.is_at_rest()
        });
        assert!(frames.is_some_and(|frames| f64::from(frames as u32) < 3.0 * rate));
        let still = motion.clone();
        for seconds in LATER {
            motion.advance(seconds);
            assert!(motion.is_at_rest() && motion.state() == SwipeState::Open);
            assert_eq!((motion.body(), motion.buttons()), (still.body(), still.buttons()));
        }
    }
}

#[test]
fn a_glide_that_ended_stays_at_its_rest_and_gives_no_more_keys() {
    let edges = Edges { furthest: 2000.0, length: 600.0, bounces_at_start: true, bounces_at_end: true };
    for velocity in [-7000.0, -20.0, 0.0, 300.0, 9000.0] {
        let plan = GlidePlan::new(5.0, 700.0, velocity, edges, 2.0, None);
        let mut samples = GlideSamples::default();
        for later in LATER {
            let time = plan.finish() + later;
            assert_eq!((plan.offset(time), plan.speed(time)), (plan.rest(), 0.0));
            plan.samples(time, None, &mut samples);
            assert_eq!((samples.times.len(), samples.offsets[1]), (2, plan.rest()));
        }
    }
}

#[test]
fn a_ring_that_ended_has_one_frame_left() {
    let mut model = RadialProgress::default();
    model.set(RadialState { glyph: Glyph::Remote, ..RadialState::default() }, false, 0.0, false);
    model.set(RadialState { glyph: Glyph::Fetching, progress: 0.4, force: false }, true, 1.0, false);
    model.advance(3.0);
    let still = model.frame(3.0);
    for later in LATER {
        assert!(!model.is_animating() && model.horizon() == 0.0);
        let frames = model.frames(3.0 + later);
        assert_eq!(frames.len(), 1);
        assert_eq!((frames[0].body, frames[0].ring()), (still.body, still.ring()));
        model.advance(3.0 + later);
    }
}

#[test]
fn a_bar_a_press_and_a_timer_that_ended_ask_for_nothing() {
    let geometry = LinearGeometry::default();
    let bounds = Rect::new(0.0, 0.0, 200.0, 20.0);
    let (from, to) = (geometry.parts(0.2, &bounds, 2.0, None), geometry.parts(0.8, &bounds, 2.0, None));
    let glide = LinearGlide::new(Some(&from), &to, Some(Curve::spring(0.4, 0.3, 0.1)), 5.0).unwrap();
    let mut run = LinearPlayback::default();
    run.apply(
        &Playback { duration: 4.0, begin: Some(5.0), offset: 0.0, speed: 1.0, seek: None },
        5.0,
        200.0,
        bounds,
        true,
    );
    let press = PressScale::new(0.95, true, false, None, false).unwrap();
    let mut timer = FireTimer::default();
    timer.set(9.0, 4.0, false, false, 5.0);
    timer.events(9.0, true);
    for later in LATER {
        let time = 9.0 + later;
        assert!(glide.is_over(time) && glide.place(to, time) == to);
        assert!(!run.is_running(time) && run.wait(time, 400.0).is_none() && run.fraction(time) == 1.0);
        assert!(!press.is_moving(time) && press.value(time) == 0.95);
        assert!(timer.due(time, true).is_none() && timer.events(time, true) == FireTimerEvents::default());
    }
}

#[test]
fn movements_with_broken_numbers_end() {
    for broken in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        for (start, speed, width) in [(0.0, 0.0, 400.0), (300.0, broken, 400.0), (300.0, 0.0, broken)] {
            let mut motion = SwipeMotion::default();
            motion.configure(SwipeParameters { width: 400.0, count: 2, ..SwipeParameters::default() });
            motion.begin(0.0);
            motion.change(start, 0.0, f64::MAX, false);
            motion.change(broken, speed, f64::MAX, false);
            motion.configure(SwipeParameters { width, ..*motion.parameters() });
            motion.end(broken, speed, false, true);
            (0..1200).for_each(|_| motion.advance(1.0 / 120.0));
            assert!(motion.is_at_rest() && motion.body().value.is_finite(), "{broken} {start} {width}");
        }
        let edges = Edges { furthest: 9000.0, length: 600.0, bounces_at_start: true, bounces_at_end: true };
        let still = GlidePlan::new(10.0, 500.0, broken, edges, 2.0, None);
        assert_eq!([still.finish(), still.offset(10.0), still.offset(20.0)], [10.0, 500.0, 500.0]);
        assert!(
            GlidePlan::new(10.0, 500.0, 3000.0, Edges { furthest: broken, ..edges }, 2.0, None).finish().is_finite()
        );
        let geometry = LinearGeometry::default();
        let bounds = Rect::new(0.0, 0.0, 200.0, 20.0);
        let (from, to) = (geometry.parts(0.2, &bounds, 2.0, None), geometry.parts(0.8, &bounds, 2.0, None));
        for (duration, delay) in [(broken, 0.0), (1.0, broken)] {
            assert!(LinearGlide::new(Some(&from), &to, Some(Curve::named("linear", duration, delay)), 0.0).is_none());
        }
    }
    assert_eq!(KeyframeClock::starting(&KeyframeOptions::default(), f64::NAN).progress(5.0), None);
}

#[test]
fn a_glide_without_an_end_gives_no_endless_list_of_keys() {
    let edges = Edges { furthest: 9000.0, length: 600.0, bounces_at_start: false, bounces_at_end: false };
    let frames = GlideFrames::new(10.0, 1.0 / 120.0);
    let plan = GlidePlan::new(f64::INFINITY, 500.0, 3000.0, edges, 2.0, Some(frames));
    let mut samples = GlideSamples::default();
    plan.samples(10.0, None, &mut samples);
    assert_eq!(samples.times, [10.0, f64::INFINITY]);
}
