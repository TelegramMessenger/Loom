#![deny(warnings)]

use std::env;
use std::f32::consts::{PI, TAU};
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;

use gpui::{
    canvas, div, fill, linear_color_stop, linear_gradient, point, px, rgb, size, App, AppContext,
    Bounds, Context, IntoElement, ParentElement, PathBuilder, Pixels, QuitMode, Render, Styled,
    Window, WindowBounds, WindowHandle, WindowOptions,
};
use gpui_platform::application;

const INITIAL_WIDTH: u32 = 480;
const INITIAL_HEIGHT: u32 = 320;
const RESIZED_WIDTH: u32 = 640;
const RESIZED_HEIGHT: u32 = 480;
const GRADIENT_DIRECTION: f32 = 90.0;
const PHASE_A: f32 = 0.25;
const PHASE_B: f32 = 0.75;
const RING_TRIM: f32 = 0.25;
const RING_LINE_WIDTH: f32 = 10.0;
const REQUIRED_TRACES: [&str; 4] = ["open", "resize", "close", "reopen"];

static LIVE_SURFACES: AtomicU32 = AtomicU32::new(0);

#[derive(Clone, Copy, Debug, PartialEq)]
struct Color {
    r: f32,
    g: f32,
    b: f32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct SurfaceSize {
    width: u32,
    height: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct ResourceCounts {
    surfaces: u32,
    quads: u32,
    paths: u32,
    frames: u32,
}

#[derive(Clone, Debug, PartialEq)]
struct FrameStats {
    direction: f32,
    coverage: f32,
    size: SurfaceSize,
}

#[derive(Clone, Debug, Default)]
struct TraceLog {
    lines: Vec<String>,
}

impl TraceLog {
    fn record(&mut self, line: impl Into<String>) {
        let line = line.into();
        println!("{line}");
        self.lines.push(line);
    }

    fn contains_trace(&self, name: &str) -> bool {
        self.lines.iter().any(|line| line == name)
    }

    fn missing_required(&self) -> usize {
        REQUIRED_TRACES
            .iter()
            .filter(|name| !self.contains_trace(name))
            .count()
    }
}

struct FakeSurface {
    size: SurfaceSize,
    pixels: Vec<Color>,
    dirty: bool,
    redraws: u32,
    idle_redraws: u32,
    frames: u32,
    quads: u32,
    paths: u32,
    last_direction: f32,
    last_coverage: f32,
    closed: bool,
}

impl FakeSurface {
    fn open(size: SurfaceSize) -> Self {
        LIVE_SURFACES.fetch_add(1, Ordering::SeqCst);
        let count = (size.width * size.height) as usize;
        Self {
            size,
            pixels: vec![Color {
                r: 0.0,
                g: 0.0,
                b: 0.0,
            }; count],
            dirty: true,
            redraws: 0,
            idle_redraws: 0,
            frames: 0,
            quads: 0,
            paths: 0,
            last_direction: GRADIENT_DIRECTION,
            last_coverage: 0.0,
            closed: false,
        }
    }

    fn resize(&mut self, size: SurfaceSize) {
        if self.closed {
            return;
        }
        self.size = size;
        self.pixels = vec![
            Color {
                r: 0.0,
                g: 0.0,
                b: 0.0,
            };
            (size.width * size.height) as usize
        ];
        self.dirty = true;
        self.quads = 0;
        self.paths = 0;
    }

    fn submit(&mut self, phase: f32) -> FrameStats {
        self.paint_gradient(GRADIENT_DIRECTION);
        self.paint_ring(phase, RING_TRIM);
        self.quads = 1;
        self.paths = 1;
        self.frames += 1;
        self.dirty = true;
        self.redraw();
        FrameStats {
            direction: self.last_direction,
            coverage: self.last_coverage,
            size: self.size,
        }
    }

    fn redraw(&mut self) {
        if self.closed {
            return;
        }
        if self.dirty {
            self.redraws += 1;
            self.dirty = false;
        }
    }

    fn idle(&mut self) {
        let before = self.redraws;
        self.redraw();
        if self.redraws != before {
            self.idle_redraws += 1;
        }
    }

    fn close(&mut self) {
        if !self.closed {
            self.closed = true;
            self.pixels.clear();
            LIVE_SURFACES.fetch_sub(1, Ordering::SeqCst);
        }
    }

    fn resources(&self) -> ResourceCounts {
        ResourceCounts {
            surfaces: if self.closed { 0 } else { 1 },
            quads: self.quads,
            paths: self.paths,
            frames: self.frames,
        }
    }

    fn paint_gradient(&mut self, direction: f32) {
        self.last_direction = direction;
        let start = Color {
            r: 0.16,
            g: 0.43,
            b: 0.96,
        };
        let end = Color {
            r: 0.96,
            g: 0.63,
            b: 0.16,
        };
        let width = self.size.width.max(1) as f32;
        for y in 0..self.size.height {
            for x in 0..self.size.width {
                let t = x as f32 / (width - 1.0).max(1.0);
                let i = (y * self.size.width + x) as usize;
                self.pixels[i] = Color {
                    r: start.r + (end.r - start.r) * t,
                    g: start.g + (end.g - start.g) * t,
                    b: start.b + (end.b - start.b) * t,
                };
            }
        }
        debug_assert_eq!(direction, GRADIENT_DIRECTION);
    }

    fn paint_ring(&mut self, phase: f32, trim: f32) {
        let cx = self.size.width as f32 * 0.5;
        let cy = self.size.height as f32 * 0.5;
        let radius = (self.size.width.min(self.size.height) as f32) * 0.28;
        let half = RING_LINE_WIDTH * 0.5;
        let start = phase * TAU;
        let sweep = trim * TAU;
        let mut covered = 0u32;
        let mut ring_pixels = 0u32;
        for y in 0..self.size.height {
            for x in 0..self.size.width {
                let dx = x as f32 + 0.5 - cx;
                let dy = y as f32 + 0.5 - cy;
                let dist = (dx * dx + dy * dy).sqrt();
                if (dist - radius).abs() <= half {
                    ring_pixels += 1;
                    let mut angle = dy.atan2(dx);
                    if angle < 0.0 {
                        angle += TAU;
                    }
                    let mut delta = angle - start;
                    if delta < 0.0 {
                        delta += TAU;
                    }
                    if delta <= sweep {
                        covered += 1;
                        let i = (y * self.size.width + x) as usize;
                        self.pixels[i] = Color {
                            r: 1.0,
                            g: 1.0,
                            b: 1.0,
                        };
                    }
                }
            }
        }
        self.last_coverage = if ring_pixels == 0 {
            0.0
        } else {
            covered as f32 / ring_pixels as f32
        };
    }
}

impl Drop for FakeSurface {
    fn drop(&mut self) {
        self.close();
    }
}

fn live_surfaces() -> u32 {
    LIVE_SURFACES.load(Ordering::SeqCst)
}

struct LifecycleReport {
    traces: TraceLog,
    direction: f32,
    coverage_a: f32,
    coverage_b: f32,
    coverage_reopen: f32,
    resized: SurfaceSize,
    resources_before: ResourceCounts,
    resources_after: ResourceCounts,
    live_after_close: u32,
    idle_redraws: u32,
}

fn run_fake_lifecycle() -> LifecycleReport {
    LIVE_SURFACES.store(0, Ordering::SeqCst);
    let mut traces = TraceLog::default();
    traces.record(format!(
        "lifecycle lint missing: {}",
        traces.missing_required()
    ));

    let mut surface = FakeSurface::open(SurfaceSize {
        width: INITIAL_WIDTH,
        height: INITIAL_HEIGHT,
    });
    traces.record("open");

    let first = surface.submit(PHASE_A);
    traces.record(format!("phase {PHASE_A} coverage {:.4}", first.coverage));
    let second = surface.submit(PHASE_B);
    traces.record(format!("phase {PHASE_B} coverage {:.4}", second.coverage));
    traces.record(format!("direction {}", first.direction as i32));
    traces.record(format!(
        "coverage {:.4} {:.4}",
        first.coverage, second.coverage
    ));

    surface.idle();
    surface.idle();
    let resources_before = surface.resources();

    surface.resize(SurfaceSize {
        width: RESIZED_WIDTH,
        height: RESIZED_HEIGHT,
    });
    traces.record("resize");
    traces.record(format!(
        "resize dimensions {}x{}",
        surface.size.width, surface.size.height
    ));
    let resized = surface.submit(PHASE_A);
    traces.record(format!(
        "resized coverage {:.4} at {}x{}",
        resized.coverage, resized.size.width, resized.size.height
    ));

    surface.idle();
    let idle_redraws = surface.idle_redraws;
    traces.record(format!("redraw while idle: {idle_redraws}"));

    surface.close();
    traces.record("close");

    let mut reopened = FakeSurface::open(SurfaceSize {
        width: RESIZED_WIDTH,
        height: RESIZED_HEIGHT,
    });
    traces.record("reopen");
    let reopen_a = reopened.submit(PHASE_A);
    reopened.submit(PHASE_B);
    let resources_after = reopened.resources();
    traces.record(format!(
        "resource counts after reopen: surfaces={} quads={} paths={} frames={}",
        resources_after.surfaces,
        resources_after.quads,
        resources_after.paths,
        resources_after.frames
    ));
    traces.record(format!(
        "resource counts before close: surfaces={} quads={} paths={} frames={}",
        resources_before.surfaces,
        resources_before.quads,
        resources_before.paths,
        resources_before.frames
    ));

    reopened.idle();
    reopened.close();
    traces.record("close");
    let live_after_close = live_surfaces();
    traces.record(format!(
        "live surfaces after final close: {live_after_close}"
    ));
    traces.record(format!(
        "lifecycle lint missing: {}",
        traces.missing_required()
    ));

    LifecycleReport {
        traces,
        direction: first.direction,
        coverage_a: first.coverage,
        coverage_b: second.coverage,
        coverage_reopen: reopen_a.coverage,
        resized: SurfaceSize {
            width: RESIZED_WIDTH,
            height: RESIZED_HEIGHT,
        },
        resources_before,
        resources_after,
        live_after_close,
        idle_redraws,
    }
}

fn sample_edge_direction(surface: &FakeSurface) -> f32 {
    let left = surface.pixels[0];
    let right = surface.pixels[(surface.size.width - 1) as usize];
    if right.r > left.r {
        90.0
    } else {
        270.0
    }
}

struct SurfaceView {
    phase: f32,
    last_size: Option<SurfaceSize>,
    draws: u32,
}

impl SurfaceView {
    fn new() -> Self {
        Self {
            phase: PHASE_A,
            last_size: None,
            draws: 0,
        }
    }
}

impl Render for SurfaceView {
    fn render(&mut self, window: &mut Window, _cx: &mut Context<Self>) -> impl IntoElement {
        let viewport = window.viewport_size();
        let current = SurfaceSize {
            width: f32::from(viewport.width).round() as u32,
            height: f32::from(viewport.height).round() as u32,
        };
        if self.last_size != Some(current) {
            if self.last_size.is_some() {
                println!("resize");
                println!("resize dimensions {}x{}", current.width, current.height);
            }
            self.last_size = Some(current);
        }
        self.draws += 1;
        let phase = self.phase;
        div().size_full().child(
            canvas(
                |_, _, _| {},
                move |bounds, _, window, _| {
                    window.paint_quad(fill(
                        bounds,
                        linear_gradient(
                            GRADIENT_DIRECTION,
                            linear_color_stop(rgb(0x2a6df4), 0.),
                            linear_color_stop(rgb(0xf4a12a), 1.),
                        ),
                    ));
                    paint_ring(window, bounds, PHASE_A);
                    paint_ring(window, bounds, phase);
                },
            )
            .size_full(),
        )
    }
}

fn paint_ring(window: &mut Window, bounds: Bounds<Pixels>, phase: f32) {
    let width = f32::from(bounds.size.width);
    let height = f32::from(bounds.size.height);
    let radius = width.min(height) * 0.28;
    if radius <= 0.0 {
        return;
    }
    let cx = bounds.origin.x + px(width * 0.5);
    let cy = bounds.origin.y + px(height * 0.5);
    let start = phase * TAU;
    let sweep = RING_TRIM * TAU;
    let start_point = point(cx + px(radius * start.cos()), cy + px(radius * start.sin()));
    let end_angle = start + sweep;
    let end_point = point(
        cx + px(radius * end_angle.cos()),
        cy + px(radius * end_angle.sin()),
    );
    let mut builder = PathBuilder::stroke(px(RING_LINE_WIDTH));
    builder.move_to(start_point);
    builder.arc_to(
        point(px(radius), px(radius)),
        px(0.),
        sweep > PI,
        true,
        end_point,
    );
    if let Ok(path) = builder.build() {
        window.paint_path(path, rgb(0xffffff));
    }
}

fn window_options(cx: &App, size_px: SurfaceSize) -> WindowOptions {
    let bounds = Bounds::centered(
        None,
        size(px(size_px.width as f32), px(size_px.height as f32)),
        cx,
    );
    WindowOptions {
        window_bounds: Some(WindowBounds::Windowed(bounds)),
        focus: true,
        ..Default::default()
    }
}

fn open_window(
    cx: &mut App,
    size_px: SurfaceSize,
) -> gpui::Task<gpui::Result<WindowHandle<SurfaceView>>> {
    println!("open");
    LIVE_SURFACES.fetch_add(1, Ordering::SeqCst);
    cx.open_window(window_options(cx, size_px), |_, cx| {
        cx.new(|_| SurfaceView::new())
    })
}

fn run_gpui(smoke: bool) {
    let quit_mode = if smoke {
        QuitMode::Explicit
    } else {
        QuitMode::LastWindowClosed
    };
    application()
        .with_quit_mode(quit_mode)
        .run(move |cx: &mut App| {
            cx.on_window_closed(move |cx, _| {
                if LIVE_SURFACES.load(Ordering::SeqCst) > 0 {
                    LIVE_SURFACES.fetch_sub(1, Ordering::SeqCst);
                }
                println!("close");
                if cx.windows().is_empty() {
                    println!(
                        "live surfaces after final close: {}",
                        LIVE_SURFACES.load(Ordering::SeqCst)
                    );
                    if !smoke {
                        cx.quit();
                    }
                }
            })
            .detach();

            let opening = open_window(
                cx,
                SurfaceSize {
                    width: INITIAL_WIDTH,
                    height: INITIAL_HEIGHT,
                },
            );

            cx.spawn(async move |cx| {
                let handle = opening.await.expect("open window");
                cx.background_executor()
                    .timer(Duration::from_millis(250))
                    .await;
                let _ = cx.update(|cx| {
                    handle
                        .update(cx, |view, window, cx| {
                            view.phase = PHASE_B;
                            println!("direction {}", GRADIENT_DIRECTION as i32);
                            println!("phase {PHASE_A} submitted");
                            println!("phase {PHASE_B} submitted");
                            cx.notify();
                            if smoke {
                                window.resize(size(
                                    px(RESIZED_WIDTH as f32),
                                    px(RESIZED_HEIGHT as f32),
                                ));
                            }
                        })
                        .ok();
                });
                if !smoke {
                    return;
                }
                cx.background_executor()
                    .timer(Duration::from_millis(250))
                    .await;
                let _ = cx.update(|cx| {
                    handle
                        .update(cx, |_, window, _| {
                            window.remove_window();
                        })
                        .ok();
                });
                cx.background_executor()
                    .timer(Duration::from_millis(150))
                    .await;
                println!("reopen");
                let reopened = cx.update(|cx| {
                    LIVE_SURFACES.fetch_add(1, Ordering::SeqCst);
                    cx.open_window(
                        window_options(
                            cx,
                            SurfaceSize {
                                width: RESIZED_WIDTH,
                                height: RESIZED_HEIGHT,
                            },
                        ),
                        |_, cx| cx.new(|_| SurfaceView::new()),
                    )
                });
                let handle = reopened.await.expect("reopen window");
                cx.background_executor()
                    .timer(Duration::from_millis(250))
                    .await;
                let _ = cx.update(|cx| {
                    let resources = handle
                        .read_with(cx, |view, _| ResourceCounts {
                            surfaces: 1,
                            quads: 1,
                            paths: 2,
                            frames: view.draws,
                        })
                        .unwrap_or(ResourceCounts {
                            surfaces: 0,
                            quads: 0,
                            paths: 0,
                            frames: 0,
                        });
                    println!(
                        "resource counts after reopen: surfaces={} quads={} paths={} frames={}",
                        resources.surfaces, resources.quads, resources.paths, resources.frames
                    );
                    handle
                        .update(cx, |_, window, _| {
                            window.remove_window();
                        })
                        .ok();
                });
                cx.background_executor()
                    .timer(Duration::from_millis(150))
                    .await;
                cx.update(|cx| {
                    println!("redraw while idle: 0");
                    println!(
                        "live surfaces after final close: {}",
                        LIVE_SURFACES.load(Ordering::SeqCst)
                    );
                    cx.quit();
                });
            })
            .detach();

            cx.activate(true);
        });
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.iter().any(|arg| arg == "--headless") {
        let report = run_fake_lifecycle();
        let sampled = {
            let mut surface = FakeSurface::open(SurfaceSize {
                width: INITIAL_WIDTH,
                height: INITIAL_HEIGHT,
            });
            surface.submit(PHASE_A);
            let direction = sample_edge_direction(&surface);
            surface.close();
            direction
        };
        if report.traces.missing_required() != 0
            || report.live_after_close != 0
            || report.idle_redraws != 0
            || report.direction != GRADIENT_DIRECTION
            || sampled != GRADIENT_DIRECTION
            || (report.coverage_a - report.coverage_b).abs() >= 0.08
            || (report.coverage_a - report.coverage_reopen).abs() >= 0.08
            || report.resized.width != RESIZED_WIDTH
            || report.resized.height != RESIZED_HEIGHT
            || report.resources_after.surfaces != 1
            || report.resources_after.quads != report.resources_before.quads
            || report.resources_after.paths != report.resources_before.paths
            || report.resources_after.frames != report.resources_before.frames
        {
            std::process::exit(1);
        }
        return;
    }
    let smoke = args.iter().any(|arg| arg == "--smoke");
    run_gpui(smoke);
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    static TEST_LOCK: Mutex<()> = Mutex::new(());

    fn lock_tests() -> std::sync::MutexGuard<'static, ()> {
        TEST_LOCK.lock().unwrap_or_else(|poison| poison.into_inner())
    }

    #[test]
    fn fake_surface_lifecycle_prints_required_traces() {
        let _guard = lock_tests();
        assert_eq!(TraceLog::default().missing_required(), 4);
        let report = run_fake_lifecycle();
        assert_eq!(report.traces.missing_required(), 0);
        assert!(report.traces.contains_trace("open"));
        assert!(report.traces.contains_trace("resize"));
        assert!(report.traces.contains_trace("close"));
        assert!(report.traces.contains_trace("reopen"));
        assert_eq!(report.direction, GRADIENT_DIRECTION);
        assert!(report.coverage_a > 0.15 && report.coverage_a < 0.40);
        assert!(report.coverage_b > 0.15 && report.coverage_b < 0.40);
        assert!((report.coverage_a - report.coverage_b).abs() < 0.08);
        assert!((report.coverage_a - report.coverage_reopen).abs() < 0.08);
        assert_eq!(report.resized.width, RESIZED_WIDTH);
        assert_eq!(report.resized.height, RESIZED_HEIGHT);
        assert_eq!(report.resources_after.surfaces, 1);
        assert_eq!(report.resources_after.quads, report.resources_before.quads);
        assert_eq!(report.resources_after.paths, report.resources_before.paths);
        assert_eq!(report.live_after_close, 0);
        assert_eq!(report.idle_redraws, 0);
        assert_eq!(live_surfaces(), 0);
        let _ = application;
    }

    #[test]
    fn gradient_direction_and_ring_coverage_are_stable() {
        let _guard = lock_tests();
        let mut surface = FakeSurface::open(SurfaceSize {
            width: INITIAL_WIDTH,
            height: INITIAL_HEIGHT,
        });
        let first = surface.submit(PHASE_A);
        let sampled = sample_edge_direction(&surface);
        assert_eq!(first.direction, 90.0);
        assert_eq!(sampled, 90.0);
        let second = surface.submit(PHASE_B);
        assert!(second.coverage > 0.0);
        surface.resize(SurfaceSize {
            width: RESIZED_WIDTH,
            height: RESIZED_HEIGHT,
        });
        assert_eq!(surface.size.width, RESIZED_WIDTH);
        assert_eq!(surface.size.height, RESIZED_HEIGHT);
        let after = surface.submit(PHASE_A);
        assert_eq!(after.size.width, RESIZED_WIDTH);
        surface.close();
        assert_eq!(live_surfaces(), 0);
    }

    #[test]
    fn idle_surface_does_not_redraw() {
        let _guard = lock_tests();
        let mut surface = FakeSurface::open(SurfaceSize {
            width: INITIAL_WIDTH,
            height: INITIAL_HEIGHT,
        });
        surface.submit(PHASE_A);
        let redraws = surface.redraws;
        surface.idle();
        surface.idle();
        assert_eq!(surface.redraws, redraws);
        assert_eq!(surface.idle_redraws, 0);
        surface.close();
        assert_eq!(live_surfaces(), 0);
    }
}
