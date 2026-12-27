include!(concat!(env!("OUT_DIR"), "/shared/modules.rs"));

extern crate loom_bridge as _;

mod headless;
mod main_queue;
mod output;
mod program;
mod resources;
mod thread_keys;
mod unpacking;
