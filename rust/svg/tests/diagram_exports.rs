#![forbid(unsafe_code)]

use loom_svg::{Content, Limits, compile};

fn icon(source: &str) -> Content {
    compile(source, &Limits::SKIN_ICON).unwrap().vector
}

#[test]
fn mermaid_flowchart_keeps_the_node_and_its_border() {
    let exported = r#"<svg viewBox="0 0 60 114" style="--_mb:var(--mermaid-mainBkg,#f0f1fe);--_nb:var(--mermaid-nodeBorder,var(--_pb));--_pb:var(--mermaid-primaryBorderColor,#6a6fdc);--_sw:var(--mermaid-strokeWidth,2px)">
        <g transform="translate(30,20)"><rect x="-22" y="-12" width="44" height="24" fill="var(--_mb)" stroke="var(--_nb)" stroke-width="var(--_sw)"/></g></svg>"#;
    let painted = exported
        .replace("var(--_mb)", "#f0f1fe")
        .replace("var(--_nb)", "#6a6fdc")
        .replace("var(--_sw)", "2px");
    assert_eq!(icon(exported), icon(&painted));
}
