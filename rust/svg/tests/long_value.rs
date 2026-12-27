use loom_svg::{Limits, compile};

#[test]
fn a_reference_far_into_a_long_value_is_read() {
    let long = "a".repeat(90);
    let source = |last: &str| {
        format!(
            r##"<svg viewBox="0 0 10 10"><defs><linearGradient id="{long}b{long}"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs><rect width="10" height="10" fill="url(#{long}{last}{long})"/></svg>"##
        )
    };
    let written = compile(&source("&#98;"), &Limits::APP).unwrap().vector;
    let plain = compile(&source("b"), &Limits::APP).unwrap().vector;
    assert_eq!(written, plain);
}
