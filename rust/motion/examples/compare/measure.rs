use loom_motion::*;

const STEP: f64 = 1.0 / 120.0;

fn swipe_layout() -> SwipeLayout {
    let icon = SwipeIcon { size: Size { width: 64.0, height: 32.0 }, offset: 0.0, fits: true };
    let buttons = vec![ButtonLabel { title: Size { width: 30.0, height: 13.0 }, icon: Some(icon) }; 3];
    let metrics = SwipeMetrics::fitting(70.0, &buttons, false, 14.0);
    SwipeLayout { metrics, buttons, direction: -1.0, size: Size { width: 400.0, height: 70.0 }, scale: 2.0 }
}

fn open_swipe(motion: &mut SwipeMotion) {
    motion.begin(0.0);
    motion.change(60.0, 300.0, f64::MAX, false);
    motion.end(60.0, 300.0, false, true);
}

fn edges(furthest: f64) -> Edges {
    Edges { furthest, length: 600.0, bounces_at_start: true, bounces_at_end: true }
}

fn swipe(count: u64, draws: bool) -> f64 {
    let layout = swipe_layout();
    let (mut motion, mut frames, mut sum) = (SwipeMotion::default(), Vec::new(), 0.0);
    motion.configure(layout.parameters(false));
    open_swipe(&mut motion);
    for _ in 0..count {
        if draws {
            let header = layout.frame(&motion, &mut frames);
            sum += header.offset + frames[1].icon.min_x();
        } else {
            motion.advance(STEP);
            if motion.is_at_rest() {
                motion.reset();
                open_swipe(&mut motion);
            }
        }
        sum += motion.body().value;
    }
    sum
}

fn keyframes(name: &str, count: u64) -> f64 {
    let is_long = name == "keyframes-long";
    let times: Vec<f64> =
        if is_long { (0..200).map(|index| f64::from(index) / 199.0).collect() } else { vec![0.0, 0.3, 0.6, 1.0] };
    let values: Vec<f64> = (0..times.len()).map(|index| (index * index % 7) as f64).collect();
    let options = KeyframeOptions {
        times: Some(times),
        repeat_count: f32::INFINITY,
        timing: Timing::named(if is_long { "linear" } else { "easeOut" }),
        ..KeyframeOptions::default()
    };
    let segments = Segments::new(values.len(), &options, None);
    let tracks = [Track { values: &values, segments: &segments }; 4];
    let clock = KeyframeClock::new(&options, 5.0, 0.0, |time| time);
    let timeline = KeyframeTimeline { from: 0.0, to: 1.0, duration: 1.0, curve: Timing::named("easeInOut") };
    let mut sum = 0.0;
    for index in 0..count {
        let segment = if name == "keyframes-warp" {
            segments.sample_warped(&KeyframeWarp::new(&timeline, 0.0, 1.0, (index % 119) as f64 * STEP).unwrap())
        } else {
            segments.sample(clock.progress(5.0 + index as f64 * STEP).unwrap())
        };
        for track in &tracks {
            sum += track.value_in(segment);
        }
    }
    sum
}

fn radial(count: u64, draws: bool) -> f64 {
    let (mut model, mut now, mut sum) = (RadialProgress::default(), 0.0, 0.0);
    for index in 0..count {
        now += STEP;
        if index % 60 == 0 {
            let glyph = if index % 120 == 0 { Glyph::Remote } else { Glyph::Fetching };
            model.set(RadialState { glyph, progress: 0.4, force: false }, true, now, false);
        }
        if draws {
            sum += model.frames(now).last().unwrap().progress;
        } else {
            model.advance(now);
            sum += Frame::new(&model, now).shown_body().alpha;
        }
    }
    sum
}

fn linear(count: u64, moves: bool) -> f64 {
    let mut geometry = LinearGeometry::default();
    geometry.options.ranges = vec![Range { start: 0.0, end: 0.5 }, Range { start: 0.25, end: 0.75 }];
    let bounds = Rect::new(0.0, 0.0, 200.0, 20.0);
    let knob = Some(Size { width: 10.0, height: 6.0 });
    let (from, to) = (geometry.parts(0.2, &bounds, 2.0, knob), geometry.parts(0.8, &bounds, 2.0, knob));
    let glide = LinearGlide::new(Some(&from), &to, Some(Curve::named("easeOut", 0.4, 0.0)), 0.0).unwrap();
    let mut sum = 0.0;
    for index in 0..count {
        if moves {
            sum += glide.place(to, (index % 48) as f64 * STEP).progress.width();
            continue;
        }
        let value = (index % 100) as f64 / 100.0;
        let parts = geometry.parts(value, &bounds, 2.0, knob);
        for range in geometry.visible_ranges(value) {
            std::hint::black_box(geometry.range_frame(range, &parts.container, 2.0));
        }
        sum += parts.progress.width();
    }
    sum
}

fn gesture(count: u64) -> f64 {
    let monitor = GestureVelocity::new([0.0, 0.0], 0.0, AxisMode::PerEvent);
    let mut model = TrackpadGesture::new(monitor, RubberBand::new(BandGeometry::new(2_000_000.0, 400.0), 800.0));
    let mut sum = 0.0;
    for index in 0..count {
        let delta = if index % 400 < 200 { 9.0 } else { -9.0 };
        model.receive(&ScrollEvent::new([1.0, delta], index as f64 * STEP, Phase::CHANGED));
        sum += model.synchronize().origin;
    }
    sum
}

fn band(count: u64) -> f64 {
    let mut model = RubberBand::new(BandGeometry::new(2000.0, 400.0), 0.0);
    let mut sum = 0.0;
    for index in 0..count {
        model.add_delta(if index % 40 < 20 { 7.0 } else { -7.0 }, 800.0);
        sum += model.position();
    }
    sum
}

fn momentum(count: u64) -> f64 {
    let model = Momentum::new(MomentumInput {
        origin: 500.0,
        velocity: 3000.0,
        document_height: 100_000.0,
        clip_height: 600.0,
        ..MomentumInput::default()
    });
    (0..count).fold(0.0, |sum, index| sum + model.position((index % 100) as f64 * STEP))
}

fn glide(count: u64) -> f64 {
    let plan = GlidePlan::new(10.0, 500.0, 3000.0, edges(100_000.0), 2.0, None);
    (0..count).fold(0.0, |sum, index| sum + plan.offset(10.0 + (index % 100) as f64 * STEP))
}

fn glide_plan(count: u64) -> f64 {
    (0..count).fold(0.0, |sum, index| {
        let velocity = 3000.0 + (index * 7919 % 6000) as f64;
        sum + GlidePlan::new(10.0, 500.0, velocity, edges(2000.0), 2.0, None).finish()
    })
}

fn glide_samples(count: u64) -> f64 {
    let plan = GlidePlan::new(10.0, 500.0, 3000.0, edges(100_000.0), 2.0, None);
    let mut samples = GlideSamples::default();
    (0..count).fold(0.0, |sum, _| {
        plan.samples(10.0, None, &mut samples);
        sum + samples.offsets[3]
    })
}

fn playback(count: u64) -> f64 {
    let mut run = LinearPlayback::default();
    let source = Playback { duration: 100.0, begin: Some(0.0), offset: 0.0, speed: 1.0, seek: None };
    run.apply(&source, 0.0, 200.0, Rect::ZERO, true);
    (0..count).fold(0.0, |sum, index| {
        let now = (index % 10_000) as f64 * STEP;
        sum + (run.fraction(now) + run.wait(now, 400.0).unwrap())
    })
}

fn press(count: u64) -> f64 {
    let scale = PressScale::new(0.95, true, false, None, false).unwrap();
    let wave = RippleWave { reach: 100.0, start: 0.0, end: None };
    let fade = PressFade { from: 0.6, to: 1.0, start: 0.0 };
    (0..count).fold(0.0, |sum, index| {
        let now = (index % 24) as f64 * STEP;
        sum + (scale.value(now) + wave.radius(now) + fade.opacity(now, false))
    })
}

fn fire(count: u64) -> f64 {
    let geometry = FireTimerGeometry::new(Size { width: 50.0, height: 50.0 }, 2.0);
    let mut list = Vec::new();
    (0..count).fold(0.0, |sum, index| {
        sparks(&geometry, 10.0, 8.0 - (index % 600) as f64 * STEP, &mut list);
        sum + list.len() as f64
    })
}

pub fn measure(name: &str, count: u64) {
    let sum = match name {
        "swipe" | "swipe-layout" => swipe(count, name == "swipe-layout"),
        "momentum" => momentum(count),
        "band" => band(count),
        "gesture" => gesture(count),
        "glide" => glide(count),
        "glide-plan" => glide_plan(count),
        "glide-samples" => glide_samples(count),
        "keyframes" | "keyframes-warp" | "keyframes-long" => keyframes(name, count),
        "radial" | "radial-frames" => radial(count, name == "radial-frames"),
        "linear" | "linear-parts" => linear(count, name == "linear"),
        "playback" => playback(count),
        "press" => press(count),
        "fire" => fire(count),
        _ => panic!("{name}"),
    };
    println!("{sum:?}");
}
