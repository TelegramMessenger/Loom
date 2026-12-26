use loom_svg::{Limits, compile};

const STACK: usize = 512 * 1024;

fn on_a_small_stack(source: String) -> usize {
    let reader = std::thread::Builder::new()
        .stack_size(STACK)
        .spawn(move || compile(&source, &Limits::APP).map(|done| done.vector.nodes.len()))
        .unwrap();
    reader.join().unwrap().unwrap()
}

#[test]
fn the_deepest_document_is_read_on_a_small_stack() {
    let open = "<g>".repeat(55);
    let close = "</g>".repeat(55);
    let groups: String = (0..7)
        .map(|n| {
            format!(
                r##"<g id="u{n}">{open}<g filter="blur(1)" mask="url(#m)" opacity=".9"><use href="#u{}"/></g>{close}</g>"##,
                n + 1
            )
        })
        .collect();
    let source = format!(
        r##"<svg viewBox="0 0 9 9"><defs><mask id="m">{open}<rect width="9" height="9" fill="white"/>{close}</mask>{groups}<rect id="u7" width="1" height="1"/></defs><use href="#u0"/></svg>"##
    );
    assert!(on_a_small_stack(source) > 0);
}

#[test]
fn nested_groups_with_a_mask_a_filter_and_a_clip_each_are_read_on_a_small_stack() {
    let open =
        r##"<g mask="url(#m)" clip-path="url(#c)" opacity=".9"><g filter="blur(1)">"##.repeat(30);
    let close = "</g></g>".repeat(30);
    let source = format!(
        r##"<svg viewBox="0 0 9 9"><defs><mask id="m"><rect width="9" height="9" fill="white"/></mask><clipPath id="c"><rect width="9" height="9"/></clipPath></defs>{open}<rect width="1" height="1"/>{close}</svg>"##
    );
    assert!(on_a_small_stack(source) > 0);
}
