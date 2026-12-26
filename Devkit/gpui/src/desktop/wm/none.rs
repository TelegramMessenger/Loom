use super::LoomHostLimits;
use futures::future::LocalBoxFuture;
use gpui::{App, Window};

pub fn is_held(_: &Window) -> bool {
    false
}

pub fn release(_: &Window, _: &App) -> Option<LocalBoxFuture<'static, ()>> {
    None
}

pub fn drop_border(_: &Window) {}

pub fn keep_on_top(_: &Window, _: bool) {}

pub fn limit(_: &Window, _: LoomHostLimits, _: LoomHostLimits, _: f32) {}
