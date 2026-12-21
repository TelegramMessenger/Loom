use super::{media, stage, text};
use gpui::{
    App, AppContext, Bounds, ClipboardItem, Context, FocusHandle, InteractiveElement, IntoElement,
    KeyDownEvent, Modifiers, MouseButton, MouseDownEvent, MouseExitEvent, MouseMoveEvent, MouseUpEvent, ParentElement,
    Render, ScrollDelta, ScrollEvent, Styled, TaskExt, TitlebarOptions, Window, WindowBounds, WindowOptions, canvas, div,
    px, size,
};
use futures::StreamExt;
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    time::{Duration, Instant},
};

#[derive(Clone, Copy)]
struct Hooks {
    frame: extern "C" fn(f32, f32, f32, f64),
    input: Option<Input>,
}

#[derive(Clone, Copy)]
struct Input {
    mouse: extern "C" fn(u32, f32, f32, u32, u32, u32),
    scroll: extern "C" fn(f32, f32, f32, f32, bool),
    key: extern "C" fn(u32, u32, u32),
}

#[derive(Default)]
struct Pending {
    redraw: bool,
    quit: bool,
    wake: Option<f64>,
    copy: Option<String>,
    url: Option<String>,
}

thread_local! {
    static PASTE: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
    static HOOKS: Cell<Option<Hooks>> = const { Cell::new(None) };
    static PENDING: RefCell<Pending> = RefCell::default();
    static START: Instant = Instant::now();
    static GENERATION: Cell<u64> = const { Cell::new(0) };
    #[cfg(feature = "capture")]
    static QUEUE: RefCell<Vec<gpui::PlatformInput>> = RefCell::default();
}

fn now() -> f64 {
    START.with(|s| s.elapsed().as_secs_f64())
}

fn hooks(f: impl FnOnce(Hooks)) {
    if let Some(hooks) = HOOKS.get() {
        f(hooks);
    }
}

fn input(f: impl FnOnce(Input)) {
    if let Some(input) = HOOKS.get().and_then(|h| h.input) {
        f(input);
    }
}

fn secondary(m: Modifiers) -> bool {
    if cfg!(target_os = "macos") { m.platform } else { m.control }
}

fn mask(m: Modifiers) -> u32 {
    u32::from(m.shift) | u32::from(m.control) << 1 | u32::from(m.alt) << 2 | u32::from(m.platform) << 3 | u32::from(secondary(m)) << 4
}

fn button(b: MouseButton) -> u32 {
    match b {
        MouseButton::Left => 0,
        MouseButton::Right => 1,
        MouseButton::Middle => 2,
        MouseButton::Navigate(_) => 3,
    }
}

fn settle(window: &mut Window, cx: &mut App) {
    let pending = PENDING.take();
    if let Some(text) = pending.copy {
        cx.write_to_clipboard(ClipboardItem::new_string(text));
    }
    if let Some(url) = pending.url {
        cx.open_url(&url);
    }
    if pending.quit {
        cx.quit();
    }
    if pending.redraw {
        window.refresh();
    }
    let Some(delay) = pending.wake else { return };
    let generation = GENERATION.get() + 1;
    GENERATION.set(generation);
    if delay <= 0.02 {
        window.on_next_frame(move |window, _| {
            if GENERATION.get() == generation {
                window.refresh();
            }
        });
        return;
    }
    window
        .spawn(cx, async move |cx| {
            cx.background_executor().timer(Duration::from_secs_f64(delay.min(3600.))).await;
            if GENERATION.get() == generation {
                let _ = cx.update(|window, _| window.refresh());
            }
        })
        .detach();
}

struct Screen {
    focus: FocusHandle,
}

const NAMED: [&str; 17] = [
    "enter", "backspace", "delete", "left", "right", "up", "down", "home", "end", "tab", "escape", "pageup", "pagedown", "a",
    "c", "x", "z",
];

fn send_text(text: &str, modifiers: Modifiers) {
    for c in text.chars() {
        input(|h| (h.key)(1, c as u32, mask(modifiers)));
    }
}

fn send_key(key: &str, text: Option<&str>, modifiers: Modifiers) {
    let command = secondary(modifiers);
    if let Some(at) = NAMED.iter().position(|n| *n == key).filter(|at| command || *at < 13) {
        input(|h| (h.key)(0, at as u32, mask(modifiers)));
    } else if !command {
        send_text(text.unwrap_or_default(), modifiers);
    }
}

impl Render for Screen {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        div()
            .size_full()
            .track_focus(&self.focus)
            .on_key_down(cx.listener(|_, event: &KeyDownEvent, window, cx| {
                let stroke = &event.keystroke;
                if secondary(stroke.modifiers) && stroke.key == "v" {
                    if let Some(paste) = PASTE.get() {
                        paste();
                    } else if let Some(pasted) = cx.read_from_clipboard().and_then(|item| item.text()) {
                        send_text(&pasted, stroke.modifiers);
                    }
                } else {
                    send_key(&stroke.key, stroke.key_char.as_deref(), stroke.modifiers);
                }
                settle(window, cx);
            }))
            .child(
                canvas(
                    |bounds, window, cx| {
                        media::sweep(cx, window);
                        text::install(window.text_system().clone());
                        stage::begin(bounds);
                        let (w, h) = (f32::from(bounds.size.width), f32::from(bounds.size.height));
                        hooks(|hooks| (hooks.frame)(w, h, window.scale_factor(), now()));
                        stage::end()
                    },
                    |_, scene, window, cx| {
                        scene.paint(window);
                        listen(window);
                        settle(window, cx);
                    },
                )
                .size_full(),
            )
    }
}

fn listen(window: &mut Window) {
    window.on_mouse_event(|e: &MouseMoveEvent, phase, window, cx| {
        if phase.bubble() {
            let held = e.pressed_button.map_or(0, |b| button(b) + 1);
            input(|h| (h.mouse)(0, e.position.x.into(), e.position.y.into(), held, 0, mask(e.modifiers)));
            settle(window, cx);
        }
    });
    window.on_mouse_event(|e: &MouseDownEvent, phase, window, cx| {
        if phase.bubble() {
            let clicks = e.click_count as u32;
            input(|h| (h.mouse)(1, e.position.x.into(), e.position.y.into(), button(e.button), clicks, mask(e.modifiers)));
            settle(window, cx);
        }
    });
    window.on_mouse_event(|e: &MouseUpEvent, phase, window, cx| {
        if phase.bubble() {
            let clicks = e.click_count as u32;
            input(|h| (h.mouse)(2, e.position.x.into(), e.position.y.into(), button(e.button), clicks, mask(e.modifiers)));
            settle(window, cx);
        }
    });
    window.on_mouse_event(|e: &MouseExitEvent, phase, window, cx| {
        if phase.bubble() {
            input(|h| (h.mouse)(3, e.position.x.into(), e.position.y.into(), 0, 0, 0));
            settle(window, cx);
        }
    });
    window.on_mouse_event(|e: &ScrollEvent, phase, window, cx| {
        if phase.bubble() {
            let unit = match e.delta {
                ScrollDelta::Pixels(d) => super::scroll::ScrollUnit::Pixels { dx: d.x.into(), dy: d.y.into() },
                ScrollDelta::Lines(d) => super::scroll::ScrollUnit::Lines { dx: d.x, dy: d.y },
            };
            let normalized = super::scroll::normalize(unit, super::scroll::DEFAULT_LINE_HEIGHT_PX);
            if !normalized.is_zero() {
                input(|h| (h.scroll)(e.position.x.into(), e.position.y.into(), normalized.dx, normalized.dy, normalized.precise));
                settle(window, cx);
            }
        }
    });
}

#[cfg(target_os = "linux")]
fn load_fonts(cx: &mut App) {
    let fonts: [&'static [u8]; 4] = [
        include_bytes!("../../fonts/IBMPlexSans-Regular.ttf"),
        include_bytes!("../../fonts/IBMPlexSans-Italic.ttf"),
        include_bytes!("../../fonts/IBMPlexSans-SemiBold.ttf"),
        include_bytes!("../../fonts/IBMPlexSans-SemiBoldItalic.ttf"),
    ];
    if let Err(e) = cx.text_system().add_fonts(fonts.into_iter().map(Into::into).collect()) {
        eprintln!("Loom fonts: {e}");
    }
}

#[cfg(not(target_os = "linux"))]
fn load_fonts(_: &mut App) {}

fn screen(window: &mut Window, cx: &mut App) -> gpui::Entity<Screen> {
    let view = cx.new(|cx| Screen { focus: cx.focus_handle() });
    let focus = view.read(cx).focus.clone();
    window.focus(&focus, cx);
    view
}

#[ffi_export]
pub fn loom_host_run(
    title: char_p::Ref<'_>,
    width: f32,
    height: f32,
    frame: extern "C" fn(f32, f32, f32, f64),
    mouse: extern "C" fn(u32, f32, f32, u32, u32, u32),
    scroll: extern "C" fn(f32, f32, f32, f32, bool),
    key: extern "C" fn(u32, u32, u32),
) -> bool {
    HOOKS.set(Some(Hooks { frame, input: Some(Input { mouse, scroll, key }) }));
    let title = title.to_str().to_owned();
    let extent = size(px(width.clamp(100., 8192.)), px(height.clamp(100., 8192.)));
    std::panic::catch_unwind(|| {
        gpui_platform::application().run(move |cx: &mut App| {
            load_fonts(cx);
            let options = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(Bounds::centered(None, extent, cx))),
                titlebar: Some(TitlebarOptions { title: Some(title.into()), ..Default::default() }),
                ..Default::default()
            };
            let window = cx.open_window(options, screen);
            let mut ready = media::notify();
            cx.spawn(async move |cx| {
                let window = window.await?;
                while ready.next().await.is_some() {
                    window.update(cx, |_, window, _| window.refresh())?;
                }
                gpui::Result::<()>::Ok(())
            })
            .detach_and_log_err(cx);
            cx.on_window_closed(|cx, _| cx.quit()).detach();
            cx.activate(true);
        });
    })
    .is_ok()
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_capture(
    path: char_p::Ref<'_>,
    width: f32,
    height: f32,
    scale: f32,
    frame: extern "C" fn(f32, f32, f32, f64),
    mouse: extern "C" fn(u32, f32, f32, u32, u32, u32),
    scroll: extern "C" fn(f32, f32, f32, f32, bool),
    key: extern "C" fn(u32, u32, u32),
    step: extern "C" fn(u32) -> bool,
) -> bool {
    HOOKS.set(Some(Hooks { frame, input: Some(Input { mouse, scroll, key }) }));
    let result = (|| -> gpui::Result<()> {
        let mut cx = gpui::HeadlessAppContext::with_platform(
            gpui_platform::current_text_system(),
            std::sync::Arc::new(()),
            gpui_platform::current_headless_renderer,
        );
        cx.update(load_fonts);
        let extent = size(px(width.clamp(16., 8192.)), px(height.clamp(16., 8192.)));
        let window: gpui::AnyWindowHandle = cx.open_window(extent, screen)?.into();
        cx.simulate_window_scale_factor_change(window, scale.clamp(1., 4.));
        let draw = |cx: &mut gpui::HeadlessAppContext| -> gpui::Result<()> {
            for _ in 0..16 {
                cx.update_window(window, |_, window, cx| {
                    window.refresh();
                    window.draw(cx).clear(cx);
                })?;
                if !media::wait() {
                    break;
                }
            }
            Ok(())
        };
        draw(&mut cx)?;
        for index in 0.. {
            if !step(index) {
                break;
            }
            for event in QUEUE.take() {
                cx.update_window(window, |_, window, cx| window.dispatch_event(event, cx))?;
                draw(&mut cx)?;
            }
            draw(&mut cx)?;
        }
        let image = cx.capture_screenshot(window)?;
        let extent = image.size();
        let mut pixels = image.into_bytes();
        for p in pixels.chunks_exact_mut(4) {
            p.swap(0, 2);
        }
        image::save_buffer(path.to_str(), &pixels, extent.width.0 as u32, extent.height.0 as u32, image::ColorType::Rgba8)?;
        Ok(())
    })();
    if let Err(e) = &result {
        eprintln!("Loom capture: {e:#}");
    }
    result.is_ok()
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_mouse(kind: u32, x: f32, y: f32, secondary: bool) {
    let position = gpui::point(px(x), px(y));
    let button = if secondary { MouseButton::Right } else { MouseButton::Left };
    let modifiers = Modifiers::default();
    let event = match kind {
        0 => gpui::PlatformInput::MouseMove(MouseMoveEvent { position, pressed_button: None, modifiers }),
        1 => gpui::PlatformInput::MouseDown(MouseDownEvent { button, position, modifiers, click_count: 1, first_mouse: false }),
        _ => gpui::PlatformInput::MouseUp(MouseUpEvent { button, position, modifiers, click_count: 1 }),
    };
    QUEUE.with_borrow_mut(|q| q.push(event));
}

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_scroll(x: f32, y: f32, dx: f32, dy: f32) {
    let event = ScrollEvent {
        position: gpui::point(px(x), px(y)),
        delta: ScrollDelta::Pixels(gpui::point(px(dx), px(dy))),
        ..Default::default()
    };
    QUEUE.with_borrow_mut(|q| q.push(gpui::PlatformInput::Scroll(event)));
}

#[cfg(all(feature = "capture", target_os = "macos"))]
const HOST: gpui::OperatingSystem = gpui::OperatingSystem::Mac;
#[cfg(all(feature = "capture", target_os = "windows"))]
const HOST: gpui::OperatingSystem = gpui::OperatingSystem::Windows;
#[cfg(all(feature = "capture", not(any(target_os = "macos", target_os = "windows"))))]
const HOST: gpui::OperatingSystem = gpui::OperatingSystem::Linux;

#[cfg(feature = "capture")]
#[ffi_export]
pub fn loom_host_send_key(text: char_p::Ref<'_>, typed: bool) -> bool {
    let text = text.to_str();
    let keystroke = if typed {
        Ok(gpui::Keystroke { modifiers: Modifiers::default(), key: text.to_lowercase(), key_char: Some(text.to_owned()) })
    } else {
        gpui::Keystroke::parse_with_os(text, HOST)
    };
    let Ok(keystroke) = keystroke else { return false };
    let event = KeyDownEvent { keystroke, is_held: false, prefer_character_input: false };
    QUEUE.with_borrow_mut(|q| q.push(gpui::PlatformInput::KeyDown(event)));
    true
}

#[ffi_export]
pub fn loom_host_redraw() {
    PENDING.with_borrow_mut(|p| p.redraw = true);
}

#[ffi_export]
pub fn loom_host_wake(seconds: f64) {
    if seconds.is_finite() {
        PENDING.with_borrow_mut(|p| p.wake = Some(p.wake.map_or(seconds, |w| w.min(seconds)).max(0.)));
    }
}

#[ffi_export]
pub fn loom_host_on_paste(paste: extern "C" fn()) {
    PASTE.set(Some(paste));
}

#[ffi_export]
pub fn loom_host_copy(text: char_p::Ref<'_>) {
    PENDING.with_borrow_mut(|p| p.copy = Some(text.to_str().to_owned()));
}

#[ffi_export]
pub fn loom_host_open_url(url: char_p::Ref<'_>) {
    let url = url.to_str();
    if url.starts_with("https://") || url.starts_with("http://") {
        PENDING.with_borrow_mut(|p| p.url = Some(url.to_owned()));
    }
}

#[ffi_export]
pub fn loom_host_quit() {
    PENDING.with_borrow_mut(|p| p.quit = true);
}
