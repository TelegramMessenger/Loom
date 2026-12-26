use loom_ascii_3d::{Cell, Composer, Config, Error, Frame, Image, Masks};

#[test]
fn masks_blend_or_leave_paper_and_clip_the_last_cell() {
    let frame = Frame {
        width: 2,
        height: 1,
        cols: 2,
        rows: 1,
        cell: [3, 1],
        pixels: &[0; 8],
        info: &[[0; 4]; 2],
        config: Config { crisp: true, edges: false, ..Config::default() },
        ..Frame::default()
    };
    let cell = Cell { ink: [255, 0, 0], paper: [0, 0, 255], glyph: 0, mode: 0 };
    let mut image = Image {
        frame: &frame,
        atlas: Masks { slot: frame.cell, alpha: &[255, 128, 0] },
        coarse: &[cell, Cell { glyph: 9, ..cell }],
        fine: None,
        detail: &[],
    };
    let mut pixels = [0; 16];
    let mut composer = Composer::default();
    composer.compose(&image, 4, 1, &mut pixels).expect("clipped cell");
    assert_eq!(pixels, [255, 0, 0, 255, 128, 0, 127, 255, 0, 0, 255, 255, 0, 0, 255, 255]);
    image.atlas.alpha = &[255, 128];
    assert_eq!(composer.compose(&image, 4, 1, &mut pixels), Err(Error::Length));
    assert_eq!(composer.compose(&image, usize::MAX, 1, &mut pixels), Err(Error::Dimensions));
    image.atlas.alpha = &[];
    assert_eq!(composer.compose(&image, 3, 1, &mut pixels), Err(Error::Length));
}

#[test]
fn missing_plain_node_is_an_error() {
    let frame = Frame {
        width: 1,
        height: 1,
        cols: 1,
        rows: 1,
        cell: [1, 1],
        pixels: &[12; 4],
        depth: &[0.5],
        info: &[[0, 4, 255, 0]; 1],
        ..Frame::default()
    };
    let image = Image {
        frame: &frame,
        atlas: Masks { slot: [1, 1], alpha: &[] },
        coarse: &[Cell { mode: 2, ..Cell::default() }],
        fine: None,
        detail: &[],
    };
    assert_eq!(Composer::default().compose(&image, 1, 1, &mut [0; 4]), Err(Error::Length));
}
