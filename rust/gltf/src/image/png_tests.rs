use super::{Image, Options, decode};

const FIXTURES: &[(&[u8], usize, usize, u32)] = &[
    (
        include_bytes!("../../../../Tests/Fixtures/gltf/png/gray-with-alpha.png"),
        5,
        5,
        0x1a2a0f66,
    ),
    (
        include_bytes!("../../../../Tests/Fixtures/gltf/png/deep-color.png"),
        6,
        5,
        0xc5fc33c0,
    ),
    (
        include_bytes!("../../../../Tests/Fixtures/gltf/png/black-and-white.png"),
        9,
        7,
        0x4cbb1d53,
    ),
    (
        include_bytes!("../../../../Tests/Fixtures/gltf/png/interlaced-color.png"),
        5,
        5,
        0x46df3865,
    ),
    (
        include_bytes!("../../../../Tests/Fixtures/gltf/png/interlaced-palette.png"),
        5,
        17,
        0xed5cc4a8,
    ),
];

fn options(pixels: usize, dimension: usize) -> Options {
    let mut options = Options::from(loom_model_payload::Limits::UNTRUSTED);
    options.source_pixels = pixels;
    options.limits.texture_dimension = dimension;
    options
}

#[test]
fn pixel_checksums_bounds_and_scaled_rows_match_the_reference() {
    for &(bytes, w, h, crc) in FIXTURES {
        let image = decode(bytes, options(w * h, 32), true).unwrap();
        assert_eq!((image.width, image.height), (w, h));
        assert_eq!(loom_wire_bytes::crc32(&image.pixels), crc);
        for limit in [1, 3, 7, 32] {
            let expected = Image::render(w, h, limit, |y, row| {
                row.copy_from_slice(&image.pixels[y * w * 4..(y + 1) * w * 4])
            });
            let actual = decode(bytes, options(w * h, limit), true).unwrap();
            assert_eq!(
                (actual.width, actual.height),
                (expected.width, expected.height)
            );
            assert_eq!(actual.pixels, expected.pixels);
        }
        for limit in [1, 32] {
            assert!(decode(bytes, options(w * h - 1, limit), true).is_none());
        }
        for n in 0..bytes.len() {
            assert!(decode(&bytes[..n], options(1024, 32), true).is_none());
        }
        for i in 16..33 {
            let mut changed = bytes.to_vec();
            changed[i] ^= 1;
            assert!(decode(&changed, options(1024, 32), true).is_none());
        }
    }
}

fn filtered_png(
    width: usize,
    depth: u8,
    kind: u8,
    rows: &[Vec<u8>],
    distance: usize,
    filter: impl Fn(usize) -> u8,
) -> Vec<u8> {
    let mut scan = Vec::new();
    for (y, row) in rows.iter().enumerate() {
        let mode = filter(y);
        scan.push(mode);
        for (x, &value) in row.iter().enumerate() {
            let left = x.checked_sub(distance).map_or(0, |i| row[i]);
            let above = if y == 0 { 0 } else { rows[y - 1][x] };
            let corner = if y == 0 {
                0
            } else {
                x.checked_sub(distance).map_or(0, |i| rows[y - 1][i])
            };
            let p = i32::from(left) + i32::from(above) - i32::from(corner);
            let nearest = [left, above, corner]
                .into_iter()
                .min_by_key(|&v| (p - i32::from(v)).abs())
                .unwrap();
            let prior = [
                0,
                left,
                above,
                ((u16::from(left) + u16::from(above)) / 2) as u8,
                nearest,
                0,
            ];
            scan.push(value.wrapping_sub(prior[usize::from(mode)]));
        }
    }
    let len = u16::try_from(scan.len()).unwrap();
    let mut stored = vec![0x78, 1, 1];
    stored.extend(len.to_le_bytes());
    stored.extend((!len).to_le_bytes());
    stored.extend_from_slice(&scan);
    stored.extend(loom_wire_bytes::adler32(&scan).to_be_bytes());
    let mut header = (width as u32).to_be_bytes().to_vec();
    header.extend((rows.len() as u32).to_be_bytes());
    header.extend([depth, kind, 0, 0, 0]);
    let mut png = vec![137, 80, 78, 71, 13, 10, 26, 10];
    for (tag, body) in [
        (b"IHDR", header.as_slice()),
        (b"IDAT", stored.as_slice()),
        (b"IEND", &[]),
    ] {
        png.extend((body.len() as u32).to_be_bytes());
        let at = png.len();
        png.extend(tag);
        png.extend(body);
        png.extend(loom_wire_bytes::crc32(&png[at..]).to_be_bytes());
    }
    png
}

#[test]
fn every_filter_reconstructs_the_same_pixels() {
    let mut seed = 7u64;
    let mut next = || {
        seed = seed
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (seed >> 56) as u8
    };
    for (kind, channels) in [(0u8, 1usize), (4, 2), (2, 3), (6, 4)] {
        for depth in [1u8, 8, 16] {
            if depth == 1 && kind != 0 {
                continue;
            }
            let step = channels * usize::from(depth);
            for width in [1, 2, 9, 33] {
                let rows: Vec<Vec<u8>> = (0..40)
                    .map(|y| {
                        (0..(width * step).div_ceil(8))
                            .map(|_| if y % 3 == 0 { next() } else { next() & 7 })
                            .collect()
                    })
                    .collect();
                let read = |filter: &dyn Fn(usize) -> u8| {
                    decode(
                        &filtered_png(width, depth, kind, &rows, (step / 8).max(1), filter),
                        options(4096, 64),
                        true,
                    )
                };
                let expected = read(&|_| 0).unwrap().pixels;
                for mode in 0..5 {
                    assert_eq!(read(&|_| mode).unwrap().pixels, expected);
                }
                assert_eq!(
                    read(&|y| ((y * 7 + y / 5) % 5) as u8).unwrap().pixels,
                    expected
                );
                assert!(read(&|y| if y == 39 { 5 } else { 0 }).is_none());
            }
        }
    }
}

#[test]
fn alpha_and_missing_palette_entries_survive_resizing() {
    let bytes = include_bytes!("../../../../Tests/Fixtures/gltf/png/palette-index.png");
    assert_eq!(
        decode(bytes, options(2, 1), true).unwrap().pixels,
        [128, 0, 0, 255]
    );
    let bytes = include_bytes!("../../../../Tests/Fixtures/gltf/png/deep-gray.png");
    let image = decode(bytes, options(1024, 64), true).unwrap();
    assert_eq!((image.width, image.height), (2, 3));
    let expected = [
        255u8, 255, 255, 255, 128, 128, 128, 255, 200, 200, 200, 255, 128, 128, 128, 128, 60, 60,
        60, 255, 64, 64, 64, 128,
    ];
    assert_eq!(image.pixels.len(), expected.len());
    for (a, b) in image.pixels.iter().zip(expected) {
        assert!(a.abs_diff(b) <= 1);
    }
    let bytes = filtered_png(2, 8, 6, &[vec![255, 128, 0, 128, 10, 20, 30, 0]], 4, |_| 0);
    assert_eq!(
        decode(&bytes, options(2, 2), true).unwrap().pixels,
        [128, 64, 0, 128, 0, 0, 0, 0]
    );
}

#[test]
fn rows_of_eight_bit_colour_are_copied_with_the_rule_for_alpha() {
    let colour = [vec![255, 128, 0, 128, 10, 20, 30, 0]];
    let opaque = decode(
        &filtered_png(2, 8, 6, &colour, 4, |_| 0),
        options(2, 2),
        false,
    )
    .unwrap();
    assert_eq!(opaque.pixels, [255, 128, 0, 255, 10, 20, 30, 255]);
    let rows = [vec![1, 2, 3, 4, 5, 6]];
    for alpha in [false, true] {
        let bytes = filtered_png(2, 8, 2, &rows, 3, |_| 1);
        let image = decode(&bytes, options(2, 2), alpha).unwrap();
        assert_eq!(image.pixels, [1, 2, 3, 255, 4, 5, 6, 255]);
    }
}

#[test]
fn resampling_visits_each_row_once_and_averages_its_pixels() {
    let mut rows = Vec::new();
    let image = Image::render(19, 23, 7, |y, out| {
        assert_eq!(out.len(), 19 * 4);
        rows.push(y)
    });
    assert_eq!(rows, (0..23).collect::<Vec<_>>());
    assert_eq!((image.width, image.height), (6, 7));
    let pixels: Vec<_> = (0..16)
        .flat_map(|i| {
            [
                if i % 4 < 2 { 200 } else { 40 },
                if i < 8 { 100 } else { 0 },
                (i % 2) * 100,
                255,
            ]
        })
        .collect();
    let fit = |dim| {
        Image::render(4, 4, dim, |y, out| {
            out.copy_from_slice(&pixels[y * 16..(y + 1) * 16])
        })
    };
    assert_eq!(
        fit(2).pixels,
        [
            200, 100, 50, 255, 40, 100, 50, 255, 200, 0, 50, 255, 40, 0, 50, 255
        ]
    );
    assert_eq!(fit(4).pixels, pixels);
    let wide = Image::render(9, 2, 4, |_, out| out.fill(77));
    assert_eq!((wide.width, wide.height), (4, 1));
    assert_eq!(wide.pixels, [77; 16]);
}
