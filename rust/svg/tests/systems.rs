use loom_svg::{Limits, compile_counting};

fn outcome(source: &str, limits: &Limits) -> (Result<(), String>, usize) {
    let mut steps = 0;
    let result = compile_counting(source, limits, &mut steps);
    (result.map(drop).map_err(|error| error.message), steps)
}

#[test]
fn a_viewport_far_away() {
    let source = r#"<svg s=""x=""h=""t=""><style></style><svg f=""h=""t=""o=""viewBox="0 0 1 2":=""x="35e38"k=""><line 1=""2=""/></svg></svg>"#;
    let expected = if cfg!(target_vendor = "apple") {
        Ok(())
    } else {
        Err("bad coordinate".to_string())
    };
    assert_eq!(outcome(source, &Limits::APP).0, expected);
    let nearer = source.replace("35e38", "3.4e38");
    assert_eq!(outcome(&nearer, &Limits::APP).0, expected);
}

#[test]
fn a_filter_region_around_a_very_tall_shape() {
    let source = r#"<svg s=""><style></style><filter id="f"t=""s=""><w n=""/></filter><switch filter="url(#f)"n=""d=""><filter i=""t=""><feGaussianBlur p=""></feGaussianBlur></filter><polygon points="76.,4,73,.5e8"m=""></polygon></switch></svg>"#;
    let steps = if cfg!(target_vendor = "apple") {
        86
    } else {
        95
    };
    assert_eq!(
        outcome(source, &Limits::SKIN_ICON),
        (Err("bad coordinate".to_string()), steps)
    );
}
