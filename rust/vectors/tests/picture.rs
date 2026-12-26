use loom_vectors::table::{self, Entry, Scaling, Table, scaling_of_svg};
use loom_vectors::vector::{Limits, Node, Picture};
use loom_vectors::vector_effect::{VectorEffect, VectorShadow};

fn triangle() -> Picture<'static> {
    let shape = Node { end: 2, verb_count: 4, ..Node::default() };
    Picture {
        width: 24.0,
        height: 24.0,
        view_box: [0.0, 0.0, 24.0, 24.0],
        verbs: vec![0, 1, 1, 4].into(),
        points: [1.0, 2.0, 20.0, 2.0, 10.0, 22.0].into_iter().collect(),
        nodes: vec![Node { is_group: true, end: 2, effect: 0, ..Node::default() }, shape],
        effects: vec![VectorEffect {
            blur: 1.5,
            shadows: vec![VectorShadow { dx: -2.0, dy: 3.0, color: 0x1234_5678, ..VectorShadow::default() }],
            ..VectorEffect::default()
        }],
        ..Picture::default()
    }
}

#[test]
fn a_picture_is_the_same_after_writing_and_reading() {
    let bytes = triangle().encode();
    let picture = Picture::decode(&bytes, &Limits::SKIN_ICON).unwrap();
    assert_eq!(picture, triangle());
    assert_eq!(picture.encode(), bytes);
}

#[test]
fn every_shortened_picture_is_refused() {
    let bytes = triangle().encode();
    for end in 0..bytes.len() {
        assert!(Picture::decode(&bytes[..end], &Limits::APP).is_err(), "{end}");
    }
    let error = Picture::decode(&[&bytes[..], &[0]].concat(), &Limits::APP).unwrap_err();
    assert_eq!(error.to_string(), format!("loom decode error at {}: trailing bytes", bytes.len()));
}

#[test]
fn limits_of_untrusted_pictures_stay() {
    let mut picture = triangle();
    picture.nodes = (1..=2_001).map(|end| Node { end, ..Node::default() }).collect();
    picture.effects.clear();
    assert_eq!(picture.validate(&Limits::APP), Ok(()));
    assert_eq!(picture.validate(&Limits::UNTRUSTED), Err("too many elements"));
}

#[test]
fn a_table_finds_its_pictures_by_name() {
    let picture = triangle().encode();
    let entry = |name, scaling| Entry { name, scaling, picture: &picture };
    let bytes = table::encode(&[entry("small-1.dot", Scaling::Raster), entry("Icon_Check", Scaling::Vector)]).unwrap();
    let table = Table::open(bytes.clone(), Limits::APP).unwrap();
    assert_eq!(table.names().collect::<Vec<_>>(), ["Icon_Check", "small-1.dot"]);
    assert_eq!(table.scaling("small-1.dot"), Some(Scaling::Raster));
    assert_eq!(table.picture("Icon_Check"), Some(triangle()));
    assert_eq!(table.picture("Icon_Missing"), None);
    for end in 0..bytes.len() {
        assert!(Table::open(bytes[..end].into(), Limits::APP).is_err(), "{end}");
    }
    let same = [entry("a", Scaling::Vector), entry("a", Scaling::Vector)];
    assert_eq!(table::encode(&same).unwrap_err(), "duplicate vector name a");
    assert_eq!(table::encode(&[entry("../a", Scaling::Vector)]).unwrap_err(), "bad vector name ../a");
}

#[test]
fn scaling_comes_from_the_root_element() {
    for (text, scaling) in [
        ("<svg data-loom-scaling = 'raster' width=\"4\"></svg>", Some(Scaling::Raster)),
        ("<svg width='a \" b' data-loom-scaling='raster'></svg>", Some(Scaling::Raster)),
        ("<!-- <svg data-loom-scaling=\"raster\"> --> <svg></svg>", Some(Scaling::Vector)),
        ("<svg><g data-loom-scaling=\"raster\"/></svg>", Some(Scaling::Vector)),
        ("<svg data-loom-scaling=\"bitmap\"></svg>", None),
        ("<svg data-loom-scaling=\"raster></svg>", None),
    ] {
        assert_eq!(scaling_of_svg(text), scaling, "{text}");
    }
}
