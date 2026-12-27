use loom_svg::{Limits, compile};

fn masked_group(size: &str) -> String {
    format!(
        r##"<svg viewBox="0 0 100 100"><defs><mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="{size}" height="{size}"><rect width="100" height="100" fill="white"/></mask></defs><g mask="url(#m)"><rect width="90" height="90"/><g font-size="20"><rect width="10" height="10"/></g></g></svg>"##
    )
}

#[test]
fn the_font_size_of_a_group_does_not_reach_what_closes_its_parent() {
    let em = compile(&masked_group("5em"), &Limits::APP).unwrap().vector;
    let plain = compile(&masked_group("80"), &Limits::APP).unwrap().vector;
    assert_eq!(em, plain);
}

#[test]
fn a_masked_group_inside_a_masked_group_gives_the_outer_mask_back() {
    let source = r##"<svg viewBox="0 0 100 100"><defs><mask id="m"><rect width="100" height="100" fill="white"/></mask></defs><g id="o" mask="url(#m)"><g mask="url(#m)"><rect width="10" height="10"/></g><use href="#o"/></g></svg>"##;
    let done = compile(source, &Limits::APP).unwrap();
    assert_eq!(done.vector.nodes.len(), 5);
    assert_eq!(done.vector.clips.len(), 3);
}
