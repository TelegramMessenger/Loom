#[cfg(target_os = "windows")]
mod clipboard;
mod field;
#[cfg(feature = "capture")]
mod lifecycle;
mod media;
#[cfg(target_os = "linux")]
mod portal;
mod scroll;
mod stage;
mod surface;
mod text;
#[cfg(target_os = "windows")]
mod trace;
mod window;

#[cfg(feature = "capture")]
pub fn surface_lifecycle() -> bool {
    lifecycle::check()
}
