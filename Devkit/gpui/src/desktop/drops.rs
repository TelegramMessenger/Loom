use super::window::settle;
use gpui::{App, DragMoveEvent, ExternalPaths, FileDropEvent, InteractiveElement, Pixels, Point, Window};
use safer_ffi::prelude::*;
use std::cell::Cell;

#[derive(Clone, Copy)]
struct Hooks {
    path: extern "C" fn(char_p::Raw),
    change: extern "C" fn(u32, f32, f32),
}

const MOVED: u32 = 0;
const DROPPED: u32 = 1;
const LEFT: u32 = 2;

thread_local! {
    static HOOKS: Cell<Option<Hooks>> = const { Cell::new(None) };
    static INSIDE: Cell<bool> = const { Cell::new(false) };
}

fn enter(paths: &ExternalPaths, hooks: Hooks) {
    if INSIDE.replace(true) {
        return;
    }
    for path in paths.paths().iter().filter_map(|p| p.to_str()) {
        if let Ok(path) = char_p::Box::try_from(path.to_owned()) {
            (hooks.path)(path.as_ref().into());
        }
    }
}

fn change(kind: u32, at: Point<Pixels>, window: &mut Window, cx: &mut App) {
    if let Some(hooks) = HOOKS.get() {
        (hooks.change)(kind, at.x.into(), at.y.into());
        settle(window, cx);
    }
}

fn leave(window: &mut Window, cx: &mut App) {
    if INSIDE.replace(false) {
        change(LEFT, Point::default(), window, cx);
    }
}

pub fn accept<E: InteractiveElement>(element: E) -> E {
    element
        .on_drag_move(|event: &DragMoveEvent<ExternalPaths>, window, cx| {
            if let Some(hooks) = HOOKS.get() {
                enter(event.drag(cx), hooks);
                change(MOVED, event.event.position, window, cx);
            }
        })
        .on_drop(|paths: &ExternalPaths, window, cx| {
            if let Some(hooks) = HOOKS.get() {
                enter(paths, hooks);
                INSIDE.set(false);
                change(DROPPED, window.mouse_position(), window, cx);
            }
        })
}

pub fn listen(window: &mut Window) {
    window.on_mouse_event(|event: &FileDropEvent, phase, window, cx| {
        if phase.bubble() && matches!(event, FileDropEvent::Exited | FileDropEvent::Ended) {
            leave(window, cx);
        }
    });
}

#[ffi_export]
pub fn loom_host_on_drop(path: extern "C" fn(char_p::Raw), change: extern "C" fn(u32, f32, f32)) {
    HOOKS.set(Some(Hooks { path, change }));
}
