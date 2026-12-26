use super::Tokens;
use loom_glass::builder::{Builder, Frame};
use loom_glass::warmup;

pub fn run(_: Tokens) -> String {
    let mut builder = Builder::new(Frame::window([warmup::SIDE; 2]));
    warmup::build(&mut builder);
    builder
        .finish()
        .and_then(|program| program.encoded())
        .map_or_else(
            || "-".into(),
            |bytes| bytes.iter().map(|byte| format!("{byte:02x}")).collect(),
        )
}
