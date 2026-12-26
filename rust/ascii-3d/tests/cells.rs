use loom_ascii_3d::{Analyzer, Cell, Config, Error, Frame, Glyphs};

fn single() -> Frame<'static> {
    Frame {
        width: 1,
        height: 1,
        cols: 1,
        rows: 1,
        pixels: &[128, 128, 128, 255],
        info: &[[128, 0, 0, 128]],
        config: Config { edges: false, ..Config::default() },
        ..Frame::default()
    }
}

#[test]
fn one_texel_covers_a_cell() {
    assert_eq!(size_of::<Cell>(), 8);
    let mut out = [Cell::default()];
    let mut analyzer = Analyzer::default();
    let mut f = single();
    analyzer.analyze(&f, Glyphs::default(), None, &mut out).expect("valid grey");
    assert_eq!(out[0], Cell { ink: [180; 3], glyph: 6, paper: [49; 3], mode: 0 });
    f.sets = &[[0.5, 0., 0., 1.]];
    analyzer.analyze(&f, Glyphs::default(), None, &mut out).expect("exposure");
    assert_eq!(out[0].glyph, 3);
    f.pixels = &[255; 4];
    f.sets = &[[1., 1., 0., 1.]];
    analyzer.analyze(&f, Glyphs::default(), None, &mut out).expect("fill");
    assert_eq!((out[0].ink, out[0].paper), ([141; 3], [237; 3]));
}

#[test]
fn incomplete_and_oversized_inputs_are_rejected_before_sampling() {
    let mut analyzer = Analyzer::default();
    let mut out = [Cell::default()];
    for f in [
        Frame { pixels: &[0; 3], ..single() },
        Frame { info: &[], ..single() },
        Frame { width: usize::MAX, ..single() },
        Frame { rows: usize::MAX, ..single() },
        Frame { cell: [0, 10], ..single() },
        Frame { config: Config::default(), ..single() },
        Frame::default(),
    ] {
        assert!(analyzer.analyze(&f, Glyphs::default(), None, &mut out).is_err());
    }
    let bad = Glyphs { ramp: 0, ..Glyphs::default() };
    assert_eq!(analyzer.analyze(&single(), bad, None, &mut out).err(), Some(Error::Glyphs));
    assert_eq!(analyzer.analyze(&single(), Glyphs::default(), None, &mut []).err(), Some(Error::Length));
}

#[test]
fn four_levels_refine_only_marked_parents() {
    let mut analyzer = Analyzer::default();
    let mut out = [Cell::default(); 3];
    let frame = Frame {
        width: 3,
        cols: 3,
        pixels: &[128; 12],
        info: &[[128, 7, 0, 128]; 3],
        fine_level: 4,
        fine_rects: &[[2., 0., 3., 1.], [0., 0., 1., 1.]],
        ..single()
    };
    let glyphs = Glyphs::default();
    let table = analyzer.analyze(&frame, glyphs, Some(glyphs), &mut out).expect("fine");
    assert_eq!(table.detail.len(), 32);
    assert!(table.detail.iter().all(|c| c.glyph == 6 && c.mode == 0));
    assert_eq!(out.map(|c| c.mode), [1, 0, 1]);
}

#[test]
fn silhouettes_survive_suppressed_edges_and_scratch_reuse() {
    let mut analyzer = Analyzer::default();
    let mut out = [Cell::default()];
    let mut frame = Frame {
        width: 6,
        height: 8,
        cols: 1,
        rows: 1,
        pixels: &[128; 48 * 4],
        info: &[[128, 0, 0, 128]; 48],
        depth: &[0.5; 48],
        sets: &[[1., 0., 1., 1.]],
        ..Frame::default()
    };
    let depths: Vec<_> = (0..48).map(|i| if i % 6 < 3 { 0.5 } else { 1. }).collect();
    frame.depth = &depths;
    let table = analyzer.analyze(&frame, Glyphs::default(), None, &mut out).expect("silhouette");
    assert_eq!(table.coarse[0].glyph, 10);
    assert!(table.edges.as_chunks::<6>().0.iter().all(|&row| row == [0, 0, 5, 5, 0, 0]));
    frame.depth = &[f32::NAN; 48];
    let table = analyzer.analyze(&frame, Glyphs::default(), None, &mut out).expect("nan");
    assert_eq!(table.edges, &[0; 48]);
    assert_eq!(table.coarse[0].glyph, 6);
}
