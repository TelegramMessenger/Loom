use super::super::notify_icon;
use image::RgbaImage;
use safer_ffi::prelude::*;
use std::cell::Cell;
use winsafe::{guard::DestroyIconGuard, prelude::*};

type Send = extern "C" fn(u64, u32, u64);

thread_local! {
    static SEND: Cell<Option<Send>> = const { Cell::new(None) };
}

pub type Icons = [Option<DestroyIconGuard>; 2];

pub fn set(window: u64, icon: Option<&RgbaImage>, dpi: u32) -> Icons {
    let Some(send) = SEND.get() else { return Icons::default() };
    let icons = [notify_icon::icon_side(dpi), notify_icon::large_icon_side(dpi)].map(|side| {
        let pixels = super::square(icon?, side, super::straight)?;
        notify_icon::icon_from(pixels.into_iter().flat_map(u32::to_le_bytes).collect(), side)
    });
    for (size, icon) in (0..).zip(&icons) {
        send(window, size, icon.as_ref().map_or(0, |icon| icon.ptr() as u64));
    }
    icons
}

#[ffi_export]
pub fn loom_window_icon_sender(send: extern "C" fn(u64, u32, u64)) {
    SEND.set(Some(send));
}
