#![forbid(unsafe_code)]

mod colors;
#[path = "../desktop_input/mod.rs"]
pub mod desktop_input;
mod gestures;
mod holds;
mod hover;
mod lenses;
mod picture;
mod pointer;
mod rows;
mod scenes;
mod segments;
mod sliders;
mod steps;
mod switches;
mod tabs;
mod tilts;
mod time;
mod typing;
mod vertical;
