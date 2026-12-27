#![forbid(unsafe_code)]

use loom_aseprite_import::{Clip, Layout, parse};
mod support;
use support::{cel, chunk, file, layer};

fn pixels(bytes: &[u8], expected: [u8; 4]) {
    let mut count = 0;
    parse(bytes)
        .unwrap()
        .compose_frames(|index, canvas| {
            assert_eq!(index, 0);
            assert_eq!(canvas, &[u32::from_be_bytes(expected); 4]);
            count += 1;
        })
        .unwrap();
    assert_eq!(count, 1);
}

fn stack(mode: u8, lower: &[u8], upper: &[u8]) -> Vec<u8> {
    let mut top = layer(0, false, 255);
    top[16] = mode;
    file(
        2,
        (lower.len() * 8) as u16,
        &[
            layer(0, false, 255),
            top,
            cel(0, 2, false, &lower.repeat(4)),
            cel(1, 2, false, &upper.repeat(4)),
        ],
    )
}

#[test]
fn blend_modes_and_channel_endpoints() {
    let expected = [
        [5, 153, 91],
        [5, 153, 52],
        [251, 255, 185],
        [247, 255, 115],
        [5, 153, 91],
        [251, 255, 146],
        [255, 255, 227],
        [51, 255, 0],
        [10, 255, 104],
        [247, 255, 128],
        [246, 102, 55],
        [246, 102, 133],
        [217, 255, 239],
        [251, 255, 146],
        [217, 255, 239],
        [111, 115, 6],
        [255, 255, 237],
        [246, 102, 55],
        [255, 255, 255],
    ];
    for (mode, [r, g, b]) in expected.into_iter().enumerate() {
        pixels(
            &stack(mode as u8, &[251, 255, 146, 255], &[5, 153, 91, 255]),
            [r, g, b, 255],
        );
    }
    for mode in [19, 60] {
        let bytes = stack(mode, &[255; 4], &[255; 4]);
        let doc = parse(&bytes).unwrap();
        assert_eq!(
            doc.compose_frames(|_, _| panic!()).unwrap_err(),
            format!("aseprite layer  has blend mode {mode}, which this reader doesn't know")
        );
    }
    for (mode, a, b, v) in [
        (6, 0, 255, 0),
        (7, 255, 0, 255),
        (18, 0, 0, 0),
        (18, 204, 51, 255),
        (16, 204, 102, 255),
        (17, 51, 204, 0),
    ] {
        pixels(
            &stack(mode, &[a, a, a, 255], &[b, b, b, 255]),
            [v, v, v, 255],
        );
    }
    for mode in 12..=15 {
        pixels(&stack(mode, &[200, 255], &[100, 255]), [100, 100, 100, 255]);
    }
    pixels(&stack(1, &[200, 255], &[100, 255]), [78, 78, 78, 255]);
}

#[test]
fn opacity_and_group_isolation() {
    for (back, top, alpha, expected) in [
        (128, 255, 255, [92, 143, 92, 255]),
        (255, 255, 255, [82, 82, 31, 255]),
        (255, 128, 255, [143, 92, 41, 255]),
        (255, 255, 128, [143, 92, 41, 255]),
    ] {
        let mut upper = layer(0, false, top);
        upper[16] = 1;
        let mut paint = cel(1, 2, false, &[102, 204, 153, 255].repeat(4));
        paint[12] = alpha;
        pixels(
            &file(
                2,
                32,
                &[
                    layer(0, false, back),
                    upper,
                    cel(0, 2, false, &[204, 102, 51, 255].repeat(4)),
                    paint,
                ],
            ),
            expected,
        );
    }
    let mut inside = layer(1, false, 255);
    inside[16] = 1;
    let mut bytes = file(
        2,
        32,
        &[
            layer(0, false, 255),
            layer(0, true, 255),
            inside,
            cel(0, 2, false, &[128, 64, 32, 255].repeat(4)),
            cel(2, 2, false, &[255, 0, 255, 255].repeat(4)),
        ],
    );
    pixels(&bytes, [255, 0, 255, 255]);
    bytes[14] = 1;
    pixels(&bytes, [128, 0, 32, 255]);
}

fn clip(length: u16, direction: u8, repeats: u16) -> Clip {
    let mut tag = vec![0; 27];
    tag[0] = 1;
    tag[12..14].copy_from_slice(&(length - 1).to_le_bytes());
    tag[14] = direction;
    tag[15..17].copy_from_slice(&repeats.to_le_bytes());
    tag.extend([1, 0, b't']);
    let mut bytes = file(
        2,
        32,
        &[
            layer(0, false, 255),
            cel(0, 2, false, &[255, 0, 0, 255].repeat(4)),
            chunk(0x2018, &tag),
        ],
    );
    bytes[6..8].copy_from_slice(&length.to_le_bytes());
    let empty = file(2, 32, &[]);
    for _ in 1..length {
        bytes.extend_from_slice(&empty[128..]);
    }
    let size = bytes.len() as u32;
    bytes[..4].copy_from_slice(&size.to_le_bytes());
    parse(&bytes)
        .unwrap()
        .make_sprite_sheet("a", Layout::default())
        .unwrap()
        .clips
        .remove(0)
}

#[test]
fn ping_pong_ends_and_finite_repetitions() {
    for (length, mode, frames) in [
        (1, 2, &[0][..]),
        (1, 3, &[0]),
        (2, 2, &[0, 1]),
        (2, 3, &[1, 0]),
        (4, 2, &[0, 1, 2, 3, 2, 1]),
        (4, 3, &[3, 2, 1, 0, 1, 2]),
    ] {
        let c = clip(length, mode, 0);
        assert_eq!(c.frames, frames);
        assert!(c.looping);
    }
    for mode in 0..=3 {
        assert!(clip(3, mode, 0).looping);
    }
    for (length, mode, repeats, frames) in [
        (3, 0, 1, &[0, 1, 2][..]),
        (2, 0, 2, &[0, 1, 0, 1]),
        (4, 1, 2, &[3, 2, 1, 0, 3, 2, 1, 0]),
        (3, 2, 1, &[0, 1, 2]),
        (2, 2, 2, &[0, 1, 0]),
        (2, 2, 3, &[0, 1, 0, 1]),
        (4, 2, 2, &[0, 1, 2, 3, 2, 1, 0]),
        (3, 2, 3, &[0, 1, 2, 1, 0, 1, 2]),
        (4, 3, 1, &[3, 2, 1, 0]),
        (4, 3, 2, &[3, 2, 1, 0, 1, 2, 3]),
        (1, 2, 3, &[0, 0, 0]),
    ] {
        let c = clip(length, mode, repeats);
        assert_eq!(c.frames, frames);
        assert!(!c.looping);
    }
    assert_eq!(clip(2, 0, u16::MAX).frames.len(), 256);
    assert_eq!(clip(3, 2, u16::MAX).frames.len(), 255);
}

#[test]
fn group_pictures_start_empty_for_every_group_and_frame() {
    let mut bytes = file(
        2,
        32,
        &[
            layer(0, true, 200),
            layer(1, false, 255),
            layer(0, true, 200),
            layer(1, false, 255),
            cel(1, 2, false, &[255, 0, 0, 255].repeat(4)),
            cel(3, 1, false, &[0, 0, 255, 255]),
        ],
    );
    let green = cel(3, 1, false, &[0, 255, 0, 255]);
    let size = 16 + green.len() as u32;
    bytes.extend(size.to_le_bytes());
    bytes.extend(0xf1fa_u16.to_le_bytes());
    bytes.extend(1_u16.to_le_bytes());
    bytes.extend(100_u16.to_le_bytes());
    bytes.extend([0; 2]);
    bytes.extend(1_u32.to_le_bytes());
    bytes.extend(green);
    bytes[6] = 2;
    let length = bytes.len() as u32;
    bytes[..4].copy_from_slice(&length.to_le_bytes());
    let mut frames = Vec::new();
    parse(&bytes)
        .unwrap()
        .compose_frames(|_, canvas| frames.push(canvas.to_vec()))
        .unwrap();
    let pixel = u32::from_be_bytes;
    let red = pixel([255, 0, 0, 200]);
    assert_eq!(
        frames,
        [
            vec![pixel([45, 0, 210, 243]), red, red, red],
            vec![pixel([0, 255, 0, 200]), 0, 0, 0],
        ]
    );
}
