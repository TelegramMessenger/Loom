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

#[test]
fn clipped_mask_rows_match_per_pixel_blends() {
    let mut composer = Composer::default();
    for cw in [1, 4, 5, 6, 7, 8, 9, 10, 12, 17] {
        let ch = 5;
        let slot = [cw + 2, ch + 1];
        let mut alpha = vec![0; slot[0] * slot[1] * 64];
        for (i, a) in alpha.iter_mut().enumerate() {
            let y = i / slot[0] % slot[1];
            if y > 0 {
                *a = [0, 1, 254, 255, 127, 128][(i + y) % 6];
            }
        }
        let cell = Cell { glyph: 63, ink: [1, 255, 31], paper: [254, 0, 144], mode: 0 };
        let cells = [
            cell,
            cell,
            Cell { ink: [1, 254, 31], ..cell },
            Cell { glyph: 64, ..cell },
            Cell { paper: [255, 0, 144], ..cell },
            Cell { glyph: 0, ..cell },
            Cell { glyph: 255, ..cell },
            cell,
        ];
        for crisp in [false, true] {
            let frame = Frame {
                width: 4,
                height: 2,
                cols: 4,
                rows: 2,
                cell: [cw, ch],
                pixels: &[0; 32],
                info: &[[0; 4]; 8],
                config: Config { crisp, edges: false, ..Config::default() },
                ..Frame::default()
            };
            let image =
                Image { frame: &frame, atlas: Masks { slot, alpha: &alpha }, coarse: &cells, fine: None, detail: &[] };
            for (width, height) in [(4 * cw, 2 * ch), (4 * cw - cw / 2, 2 * ch - 1), (cw + cw.div_ceil(2), ch), (1, 2)]
            {
                let mut pixels = vec![0; width * height * 4];
                composer.compose(&image, width, height, &mut pixels).expect("mask rows");
                let coordinate = |p: usize, step: usize| ((p as f32 + 0.5) / step as f32 - 0.5).max(0.);
                let mix = |a: f32, b: f32, t: f32| a * (1. - t) + b * t;
                for (i, pixel) in pixels.as_chunks::<4>().0.iter().enumerate() {
                    let (x, y) = (i % width, i / width);
                    let c = cells[y / ch * 4 + x / cw];
                    let offset = (c.glyph as usize * slot[1] + y % ch) * slot[0] + x % cw;
                    let a = alpha.get(offset).copied().unwrap_or(0) as f32 / 255.;
                    let (u, v) = (coordinate(x, cw), coordinate(y, ch));
                    let (left, top) = (u as usize, v as usize);
                    for k in 0..3 {
                        let row = |j: usize| {
                            let at = |l: usize| cells[j.min(1) * 4 + l.min(3)].paper[k] as f32 / 255.;
                            mix(at(left), at(left + 1), u.fract())
                        };
                        let paper =
                            if crisp { c.paper[k] as f32 / 255. } else { mix(row(top), row(top + 1), v.fract()) };
                        let value = mix(paper, c.ink[k] as f32 / 255., a);
                        assert_eq!(pixel[k], (value * 255.).round_ties_even() as u8, "{cw} {x} {y} {k} {crisp}");
                    }
                    assert_eq!(pixel[3], 255);
                }
            }
        }
    }
}

#[test]
fn changing_atlases_and_plain_runs_match_the_general_path() {
    let mut composer = Composer::default();
    let mut reference = Composer::default();
    let pixels: Vec<_> = (0..17 * 9 * 4).map(|i| (i * 83) as u8).collect();
    let info = [[0; 4]; 17 * 9];
    let base = Cell { ink: [1, 231, 73], paper: [12, 46, 211], glyph: 1, mode: 0 };
    let plain = Cell { mode: 2, ..base };
    let cells = [base, plain, plain, base, base, base, plain, plain];
    for (cw, ch, count) in [(32, 32, 2), (41, 25, 1), (8, 7, 0), (6, 10, 2), (6, 10, 1), (4, 8, 2)] {
        let width = if cw == 4 { 16 } else { 17 };
        let frame = Frame {
            width,
            height: 9,
            cols: 4,
            rows: 2,
            cell: [cw, ch],
            info: &info[..width * 9],
            pixels: &pixels[..width * 9 * 4],
            fine_level: 2,
            config: Config { edges: false, ..Config::default() },
            ..Frame::default()
        };
        let alpha: Vec<_> = (0..cw * ch * count).map(|i| (i * 67) as u8).collect();
        let atlas = Masks { slot: [cw, ch], alpha: &alpha };
        let mut image = Image { frame: &frame, atlas, coarse: &cells, fine: None, detail: &[] };
        let (w, h) = (cw * 4 - 3, ch * 2 - 1);
        let mut got = vec![0; w * h * 4];
        let mut expected = got.clone();
        composer.compose(&image, w, h, &mut got).expect("ordinary");
        let general = Frame { config: Config { vignette: 1e-30, ..frame.config }, ..frame };
        image.frame = &general;
        reference.compose(&image, w, h, &mut expected).expect("general");
        assert_eq!(got, expected);
    }
}

#[test]
fn detailed_cells_over_quick_rows_match_the_general_path() {
    let mut composer = Composer::default();
    let mut reference = Composer::default();
    let info = [[0; 4]; 20];
    let depth = [0.5; 20];
    let color = |i: usize| [(i * 37) as u8, (i * 91) as u8, (i * 53) as u8];
    let cell = |i: usize, mode: u8| Cell { ink: color(i), paper: color(i + 3), glyph: (i % 6) as u8, mode };
    let coarse: Vec<_> = (0..20).map(|i| cell(i, [1, 0, 1, 1, 0, 2, 1][i % 7])).collect();
    let marked = coarse.iter().filter(|c| c.mode == 1).count();
    for level in [2, 3, 4] {
        let detail: Vec<_> = (0..marked * level * level).map(|i| cell(i * 5, 0)).collect();
        for (cw, ch) in [(6, 10), (8, 12), (7, 9), (4, 4)] {
            let frame = Frame {
                width: 5,
                height: 4,
                cols: 5,
                rows: 4,
                cell: [cw, ch],
                pixels: &[77; 80],
                info: &info,
                depth: &depth,
                fine_level: level,
                ..Frame::default()
            };
            let general = Frame { config: Config { vignette: 1e-30, ..frame.config }, ..frame };
            let small = [cw / level, ch / level];
            let alpha: Vec<_> = (0..cw * ch * 5).map(|i| (i * 67) as u8).collect();
            for used in [detail.len(), detail.len() - level * level, 0] {
                let mut image = Image {
                    frame: &frame,
                    atlas: Masks { slot: frame.cell, alpha: &alpha },
                    coarse: &coarse,
                    fine: Some(Masks { slot: small, alpha: &alpha[..small[0] * small[1] * 5] }),
                    detail: &detail[..used],
                };
                for (w, h) in [(cw * 5, ch * 4), (cw * 5 - 3, ch * 4 - 1), (cw + 1, ch)] {
                    let mut got = vec![0; w * h * 4];
                    let mut expected = got.clone();
                    composer.compose(&image, w, h, &mut got).expect("quick");
                    image.frame = &general;
                    reference.compose(&image, w, h, &mut expected).expect("general");
                    image.frame = &frame;
                    assert_eq!(got, expected, "{level} {cw} {used} {w}");
                }
            }
        }
    }
}

#[test]
fn plain_runs_check_every_node_including_the_tail() {
    for i in 0..7 {
        let mut info = [[0; 4]; 7];
        info[i][2] = 1;
        let frame = Frame {
            width: 7,
            height: 1,
            cols: 1,
            rows: 1,
            cell: [7, 1],
            pixels: &[112; 28],
            depth: &[0.5; 7],
            info: &info,
            ..Frame::default()
        };
        let image = Image {
            frame: &frame,
            atlas: Masks { slot: frame.cell, alpha: &[] },
            coarse: &[Cell { mode: 2, ..Cell::default() }],
            fine: None,
            detail: &[],
        };
        assert_eq!(Composer::default().compose(&image, 7, 1, &mut [0; 28]), Err(Error::Length));
    }
}
#[test]
fn plain_nan_exposure_packs_black() {
    let frame = Frame {
        width: 1,
        height: 1,
        cols: 1,
        rows: 1,
        cell: [1, 1],
        pixels: &[234, 25, 132, 255],
        depth: &[0.5],
        info: &[[42, 4, 0, 128]],
        sets: &[[f32::from_bits(0x7fc0_0073), 0., 0., 1.]],
        ..Frame::default()
    };
    let image = Image {
        frame: &frame,
        atlas: Masks { slot: [1, 1], alpha: &[255] },
        coarse: &[Cell { mode: 2, ..Cell::default() }],
        fine: None,
        detail: &[],
    };
    let mut pixel = [0; 4];
    Composer::default().compose(&image, 1, 1, &mut pixel).expect("plain pixel");
    assert_eq!(pixel, [0, 0, 0, 255]);
}
