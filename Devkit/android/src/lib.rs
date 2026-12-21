mod gpu;
mod stage;
mod text;
mod touch;

use touch::{TouchAction, TouchOutcome, TouchSample, TouchTracker};

use android_activity::{
    AndroidApp, InputStatus, MainEvent, PollEvent,
    input::{InputEvent, KeyAction, Keycode, MotionAction},
};
use safer_ffi::prelude::*;
use std::{
    cell::Cell,
    time::{Duration, Instant},
};

unsafe extern "C" {
    fn loom_android_start() -> bool;
    fn loom_android_frame(w: f32, h: f32, scale: f32, time: f64);
    fn loom_android_tap(x: f32, y: f32);
    fn loom_android_scroll(x: f32, y: f32, dy: f32);
    fn loom_android_back(release: bool) -> bool;
    fn loom_android_stop();
}

#[ffi_export]
pub fn loom_android_log(text: char_p::Ref<'_>) {
    log::info!("Swift {}", text.to_str());
}

thread_local! {static WAKE:Cell<Option<Instant>>=const{Cell::new(None)};}
#[unsafe(no_mangle)]
pub extern "C" fn loom_host_wake(seconds: f64) {
    let when = Instant::now() + Duration::from_secs_f64(seconds.clamp(0., 86400.));
    WAKE.set(Some(WAKE.get().map_or(when, |old| old.min(when))));
}
#[unsafe(no_mangle)]
pub extern "C" fn loom_host_redraw() {
    loom_host_wake(0.)
}

fn prepare(app: &AndroidApp) -> std::io::Result<()> {
    let root = app
        .internal_data_path()
        .ok_or_else(|| std::io::Error::other("no internal storage"))?
        .join("settings");
    let assets = app.asset_manager();
    let asset = assets
        .open(c"settings.tar")
        .ok_or_else(|| std::io::Error::other("missing settings.tar"))?;
    tar::Archive::new(asset).unpack(&root)?;
    std::env::set_current_dir(root)
}

fn input(app: &AndroidApp, scale: f32, touch: &mut TouchTracker) {
    let Ok(mut events) = app.input_events_iter() else {
        return;
    };
    while events.next(|event| {
        if let InputEvent::KeyEvent(key) = event
            && key.key_code() == Keycode::Back
            && unsafe { loom_android_back(key.action() == KeyAction::Up) }
        {
            loom_host_redraw();
            return InputStatus::Handled;
        }
        let InputEvent::MotionEvent(event) = event else {
            return InputStatus::Unhandled;
        };
        let action = match event.action() {
            MotionAction::Down => TouchAction::Down,
            MotionAction::Move => TouchAction::Move,
            MotionAction::Up => TouchAction::Up,
            _ => TouchAction::Cancel,
        };
        let pointer_count = event.pointer_count();
        if pointer_count == 0 {
            touch.reset();
            return InputStatus::Handled;
        }
        let p = event.pointer_at_index(0);
        let sample = TouchSample {
            action,
            pointer_id: p.pointer_id(),
            pointer_count,
            x: p.x() / scale,
            y: p.y() / scale,
            time_s: event.event_time() as f64 * 1e-9,
        };
        match touch.process(sample) {
            TouchOutcome::Scroll { origin_x, origin_y, dy, .. } => {
                unsafe { loom_android_scroll(origin_x, origin_y, dy) }
                loom_host_redraw();
            }
            TouchOutcome::Release { final_dy, .. } if final_dy != 0.0 => {
                unsafe { loom_android_scroll(sample.x, sample.y, final_dy) }
                loom_host_redraw();
            }
            TouchOutcome::Tap { x, y } => {
                log::info!("tap {x:.1} {y:.1}");
                unsafe { loom_android_tap(x, y) }
                loom_host_redraw();
            }
            TouchOutcome::Down { .. }
            | TouchOutcome::Release { .. }
            | TouchOutcome::Cancelled
            | TouchOutcome::Ignored => {}
        }
        InputStatus::Handled
    }) {}
}

#[unsafe(no_mangle)]
fn android_main(app: AndroidApp) {
    android_logger::init_once(
        android_logger::Config::default()
            .with_tag("LoomAndroid")
            .with_max_level(log::LevelFilter::Info),
    );
    let start = Instant::now();
    std::panic::set_hook(Box::new(|info| log::error!("{info}")));
    if let Err(e) = prepare(&app) {
        log::error!("assets: {e}");
        return;
    }
    if !unsafe { loom_android_start() } {
        return;
    }
    log::info!("settings.root loaded {:?}", start.elapsed());
    let mut gpu = None;
    let mut touch = TouchTracker::default();
    let mut running = true;
    let mut first = true;
    let mut active = false;
    while running {
        let timeout = if active && gpu.is_some() {
            WAKE.get()
                .map(|t| t.saturating_duration_since(Instant::now()))
        } else {
            None
        };
        let scale = app.config().density().unwrap_or(420) as f32 / 160.;
        app.poll_events(timeout, |event| {
            let PollEvent::Main(event) = event else {
                return;
            };
            match event {
                MainEvent::InitWindow { .. } => {
                    if let Some(win) = app.native_window() {
                        match pollster::block_on(gpu::Gpu::new(win)) {
                            Ok(renderer) => gpu = Some(renderer),
                            Err(e) => log::error!("GPU: {e}"),
                        }
                    }
                    loom_host_redraw();
                }
                MainEvent::TerminateWindow { .. } => {
                    gpu = None;
                    touch.reset();
                }
                MainEvent::WindowResized { .. }
                | MainEvent::RedrawNeeded { .. }
                | MainEvent::GainedFocus
                | MainEvent::ConfigChanged { .. } => loom_host_redraw(),
                MainEvent::Resume { .. } => {
                    active = true;
                    loom_host_redraw();
                }
                MainEvent::Pause => {
                    active = false;
                    touch.reset();
                }
                MainEvent::Destroy => running = false,
                MainEvent::InputAvailable => input(&app, scale, &mut touch),
                _ => {}
            }
        });
        if !active || !running || WAKE.get().is_none_or(|t| t > Instant::now()) {
            continue;
        }
        let (Some(renderer), Some(win)) = (&mut gpu, app.native_window()) else {
            continue;
        };
        WAKE.set(None);
        let size = [win.width() as u32, win.height() as u32];
        if size.contains(&0) {
            continue;
        }
        let begin = Instant::now();
        stage::stage(|s| s.begin(size, scale));
        unsafe {
            loom_android_frame(
                size[0] as f32 / scale,
                size[1] as f32 / scale,
                scale,
                start.elapsed().as_secs_f64(),
            )
        }
        let layout = begin.elapsed().as_micros();
        if stage::stage(|s| s.draw(renderer)) {
            log::info!(
                "frame_us={} layout_paint_us={layout}",
                begin.elapsed().as_micros()
            );
            if first {
                log::info!(
                    "first_present_us={} size={size:?} scale={scale}",
                    start.elapsed().as_micros()
                );
                first = false
            }
        } else {
            loom_host_wake(0.05)
        }
    }
    unsafe { loom_android_stop() }
}
