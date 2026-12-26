#![forbid(unsafe_code)]

mod binaural;
mod mixer;
mod resampler;
mod spatial;
mod stream;
pub mod synth;

pub use mixer::{Command, Error, Kind, Mixer, Params};
pub use resampler::{Filters, Pace};
pub use spatial::{Listener, Placement};
pub use stream::{Clip, Inputs, ReadHead};

pub const SAMPLE_RATE: u32 = 48_000;
pub const BLOCK: usize = 512;
pub const RAMP: usize = 256;
