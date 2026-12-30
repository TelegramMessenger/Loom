#![forbid(unsafe_code)]

mod colors;
#[path = "../desktop_input/mod.rs"]
pub mod desktop_input;
mod lenses;
mod gestures;
mod holds;
mod hover;
mod picture;
mod pointer;
mod scenes;
mod rows;
mod segments;
mod sliders;
mod steps;
mod switches;
mod tabs;
mod tilts;
mod time;
mod typing;
mod vertical;
