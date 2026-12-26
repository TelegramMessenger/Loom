use super::{super::shortcuts, LoomHostLimits};
use futures::{StreamExt, channel::mpsc, future::LocalBoxFuture};
use gpui::App;
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use std::error::Error;
use x11rb::{
    connection::Connection as _,
    errors::ReplyOrIdError,
    properties::{AspectRatio, WmSizeHints},
    protocol::xproto::{AtomEnum, ClientMessageEvent, ConnectionExt as _, EventMask, MapState, PropMode, Window},
    rust_connection::RustConnection,
    wrapper::ConnectionExt as _,
};

x11rb::atom_manager! {
    Atoms: AtomsCookie {
        _NET_WM_STATE,
        _NET_WM_STATE_ABOVE,
        _MOTIF_WM_HINTS,
    }
}

const FROM_THE_APP: u32 = 1;
const NO_DECORATIONS: [u32; 5] = [1 << 1, 0, 0, 0, 0];
const PRECISION: f32 = 4000.;
const SLACK: f32 = 0.01;
const MOST: f32 = 8192.;

pub fn is_held(window: &gpui::Window) -> bool {
    id(window).is_some() && shortcuts::is_pulled()
}

pub fn release(window: &gpui::Window, _: &App) -> Option<LocalBoxFuture<'static, ()>> {
    id(window)?;
    let (sender, mut receiver) = mpsc::unbounded();
    let listener = shortcuts::Listener::release(move || _ = sender.unbounded_send(()))?;
    Some(Box::pin(async move {
        receiver.next().await;
        drop(listener);
    }))
}

pub fn drop_border(window: &gpui::Window) {
    ask(window, |window, connection| {
        let hints = Atoms::new(connection)?.reply()?._MOTIF_WM_HINTS;
        Ok(connection.change_property32(PropMode::REPLACE, window, hints, hints, &NO_DECORATIONS)?.check()?)
    });
}

pub fn limit(window: &gpui::Window, limits: LoomHostLimits, old: LoomHostLimits, scale: f32) {
    ask(window, |window, connection| {
        let mut hints = WmSizeHints::get_normal_hints(connection, window)?.reply()?.unwrap_or_default();
        write(limits, has_most(limits) || has_most(old), scale, &mut hints);
        Ok(hints.set_normal_hints(connection, window)?.check()?)
    });
}

pub fn keep_on_top(window: &gpui::Window, on_top: bool) {
    ask(window, |window, connection| Ok(change(connection, window, on_top)?));
}

fn id(window: &gpui::Window) -> Option<Window> {
    match HasWindowHandle::window_handle(window).ok()?.as_raw() {
        RawWindowHandle::Xcb(handle) => Some(handle.window.get()),
        _ => None,
    }
}

fn ask(window: &gpui::Window, request: impl FnOnce(Window, &RustConnection) -> Result<(), Box<dyn Error>>) {
    let Some(window) = id(window) else { return };
    let asked = RustConnection::connect(None).map_err(Into::into).and_then(|(connection, _)| request(window, &connection));
    if let Err(error) = asked {
        eprintln!("loom: the window manager can't be asked: {error}");
    }
}

fn has_most(limits: LoomHostLimits) -> bool {
    limits.most_width > 0. || limits.most_height > 0.
}

fn write(limits: LoomHostLimits, sets_most: bool, scale: f32, hints: &mut WmSizeHints) {
    let most = |side: f32| ((if side > 0. { side } else { MOST }) * scale).floor() as i32;
    let least = |side: f32| (side * scale).ceil() as i32;
    let (width, height) = (least(limits.least_width), least(limits.least_height));
    hints.min_size = Some((width, height));
    if sets_most {
        hints.max_size = Some((most(limits.most_width).max(width), most(limits.most_height).max(height)));
    }
    hints.aspect = aspect(limits.ratio_width / limits.ratio_height);
}

fn aspect(ratio: f32) -> Option<(AspectRatio, AspectRatio)> {
    let bound = |ratio: f32| {
        let (width, height) = if ratio > 1. { (PRECISION, PRECISION / ratio) } else { (PRECISION * ratio, PRECISION) };
        AspectRatio::new(width.round().max(1.) as i32, height.round().max(1.) as i32)
    };
    (ratio.is_finite() && ratio > 0.).then(|| (bound(ratio * (1. - SLACK)), bound(ratio * (1. + SLACK))))
}

fn change(connection: &RustConnection, window: Window, on_top: bool) -> Result<(), ReplyOrIdError> {
    let atoms = Atoms::new(connection)?.reply()?;
    let root = connection.get_geometry(window)?.reply()?.root;
    if connection.get_window_attributes(window)?.reply()?.map_state == MapState::UNMAPPED {
        let mut states = states(connection, &atoms, window)?;
        states.retain(|state| *state != atoms._NET_WM_STATE_ABOVE);
        states.extend(on_top.then_some(atoms._NET_WM_STATE_ABOVE));
        connection.change_property32(PropMode::REPLACE, window, atoms._NET_WM_STATE, AtomEnum::ATOM, &states)?.check()?;
    }
    let message = ClientMessageEvent::new(32, window, atoms._NET_WM_STATE, [u32::from(on_top), atoms._NET_WM_STATE_ABOVE, 0, FROM_THE_APP, 0]);
    connection.send_event(false, root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, message)?.check()?;
    Ok(connection.flush()?)
}

fn states(connection: &RustConnection, atoms: &Atoms, window: Window) -> Result<Vec<u32>, ReplyOrIdError> {
    let property = connection.get_property(false, window, atoms._NET_WM_STATE, AtomEnum::ATOM, 0, 64)?.reply()?;
    Ok(property.value32().map(Iterator::collect).unwrap_or_default())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_least_and_the_largest_size_agree_at_every_scale() {
        for scale in [1., 1.25, 1.5, 1.75, 2.] {
            for side in 100..=1000 {
                let (side, mut hints) = (side as f32, WmSizeHints::default());
                write(LoomHostLimits { least_width: side, least_height: side, most_width: side, most_height: side, ..Default::default() }, true, scale, &mut hints);
                assert_eq!(hints.min_size, hints.max_size, "{side} at {scale}");
            }
        }
    }

    #[test]
    fn a_window_manager_keeps_every_size_with_the_right_proportions() {
        for (width, height) in [(16., 9.), (9., 16.), (4., 3.), (1., 1.)] {
            let ratio: f32 = width / height;
            let (least, most) = aspect(ratio).unwrap();
            assert!([&least, &most].iter().all(|bound| bound.numerator <= 4096 && bound.denominator <= 4096));
            let [least, most] = [least, most].map(|bound| bound.numerator as f32 / bound.denominator as f32);
            for shorter in 60..=1200 {
                let longer = (shorter as f32 * ratio.max(1. / ratio)).round();
                let (width, height) = if ratio > 1. { (longer, shorter as f32) } else { (shorter as f32, longer) };
                assert!(height * least <= width && height * most >= width, "{width} x {height}");
            }
        }
        assert!([0., f32::NAN, f32::INFINITY].into_iter().all(|ratio| aspect(ratio).is_none()));
    }
}
