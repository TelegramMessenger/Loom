#![forbid(unsafe_code)]

use loom_aseprite_import::{Layout, Sheet, parse};

#[allow(dead_code)]
mod support;
use support::{cel, chunk, file, layer};

fn frames(width: u16, height: u16, frames: &[Vec<Vec<u8>>]) -> Vec<u8> {
    let mut data = vec![0; 128];
    for (at, value) in [
        (4, 0xa5e0),
        (6, frames.len() as u16),
        (8, width),
        (10, height),
        (12, 32),
    ] {
        data[at..at + 2].copy_from_slice(&value.to_le_bytes());
    }
    data[14] = 3;
    for chunks in frames {
        let size = 16 + chunks.iter().map(Vec::len).sum::<usize>();
        data.extend((size as u32).to_le_bytes());
        data.extend(0xf1fau16.to_le_bytes());
        data.extend([0, 0, 100, 0, 0, 0]);
        data.extend((chunks.len() as u32).to_le_bytes());
        data.extend(chunks.concat());
    }
    let size = data.len() as u32;
    data[..4].copy_from_slice(&size.to_le_bytes());
    data
}

fn refused(data: &[u8], text: &str) {
    assert_eq!(parse(data).map(drop), Err(text.into()));
}

fn image() -> Vec<u8> {
    layer(0, false, 255)
}

fn pixel() -> Vec<u8> {
    cel(0, 1, false, &[255; 4])
}

#[test]
fn file_of_64_megabytes() {
    let mut data = frames(1, 1, &[vec![]]);
    data.resize(1 << 26, 0);
    assert!(parse(&data).is_ok());
    data.push(0);
    refused(&data, "aseprite file is larger than 64 MB");
}

#[test]
fn canvas_side_of_4096() {
    assert!(parse(&frames(4096, 4096, &[vec![]])).is_ok());
    refused(
        &frames(4097, 1, &[vec![]]),
        "aseprite canvas is 4097 by 1, limit 4096",
    );
    refused(
        &frames(1, 4097, &[vec![]]),
        "aseprite canvas is 1 by 4097, limit 4096",
    );
    refused(
        &frames(0, 1, &[vec![]]),
        "aseprite canvas is 0 by 1, limit 4096",
    );
}

#[test]
fn colour_depth_of_8_16_or_32() {
    let mut data = frames(1, 1, &[vec![]]);
    for depth in [8, 16, 32] {
        data[12] = depth;
        assert!(parse(&data).is_ok());
    }
    data[12] = 33;
    refused(&data, "aseprite colour depth is 33, not 8, 16 or 32");
}

#[test]
fn frame_count_of_4096() {
    assert!(parse(&frames(1, 1, &vec![vec![]; 4096])).is_ok());
    refused(
        &frames(1, 1, &vec![vec![]; 4097]),
        "aseprite has 4097 frames, limit 4096",
    );
    refused(&frames(1, 1, &[]), "aseprite has 0 frames, limit 4096");
}

#[test]
fn frame_of_at_least_16_bytes() {
    let mut data = frames(1, 1, &[vec![]]);
    assert!(parse(&data).is_ok());
    data[128] = 15;
    refused(&data, "aseprite frame has an invalid size");
}

#[test]
fn chunk_count_of_65536() {
    let empty = chunk(0x7000, &[]);
    let mut data = frames(1, 1, &[vec![empty; 65536]]);
    assert!(parse(&data).is_ok());
    data[140..144].copy_from_slice(&65537u32.to_le_bytes());
    refused(&data, "aseprite frame has too many chunks");
}

#[test]
fn layer_count_of_256() {
    assert!(parse(&file(1, 32, &vec![image(); 256])).is_ok());
    refused(
        &file(1, 32, &vec![image(); 257]),
        "aseprite has more than 256 layers",
    );
}

#[test]
fn cels_of_one_frame_4096() {
    let mut chunks = vec![image()];
    chunks.extend(vec![pixel(); 4096]);
    assert!(parse(&file(1, 32, &chunks)).is_ok());
    chunks.push(pixel());
    refused(
        &file(1, 32, &chunks),
        "aseprite frame has more than 4096 cels",
    );
}

fn tags(count: u16) -> Vec<u8> {
    let mut data = vec![0; 10];
    data[..2].copy_from_slice(&count.to_le_bytes());
    data.extend([0; 19].repeat(count.into()));
    chunk(0x2018, &data)
}

#[test]
fn tag_count_of_1024() {
    assert!(parse(&file(1, 32, &[tags(1024)])).is_ok());
    refused(
        &file(1, 32, &[tags(1025)]),
        "aseprite has more than 1024 tags",
    );
}

fn slices(count: u32) -> Vec<u8> {
    let mut data = vec![0; 14];
    data[..4].copy_from_slice(&count.to_le_bytes());
    data.extend([0; 20].repeat(count as usize));
    chunk(0x2022, &data)
}

#[test]
fn slice_count_of_4096() {
    assert!(parse(&file(1, 32, &[slices(4096)])).is_ok());
    refused(
        &file(1, 32, &[slices(4097)]),
        "aseprite has more than 4096 slices",
    );
}

fn palette(first: u32, last: u32) -> Vec<u8> {
    let mut data = vec![0; 20];
    data[4..8].copy_from_slice(&first.to_le_bytes());
    data[8..12].copy_from_slice(&last.to_le_bytes());
    data.extend([0; 6].repeat((last - first + 1) as usize));
    chunk(0x2019, &data)
}

#[test]
fn palette_index_of_65535() {
    assert!(parse(&file(1, 32, &[palette(65535, 65535)])).is_ok());
    refused(
        &file(1, 32, &[palette(65536, 65536)]),
        "aseprite palette chunk is malformed",
    );
}

#[test]
fn old_palette_index_of_255() {
    let old = |skip| chunk(4, &[1, 0, skip, 2, 1, 2, 3, 4, 5, 6]);
    assert!(parse(&file(1, 32, &[old(254)])).is_ok());
    refused(
        &file(1, 32, &[old(255)]),
        "aseprite palette chunk is malformed",
    );
}

#[test]
fn cel_side_of_4096() {
    let raw = |width: u16, height: u16| {
        let mut data = vec![0; 16];
        data[6] = 255;
        data.extend(width.to_le_bytes());
        data.extend(height.to_le_bytes());
        data.resize(data.len() + usize::from(width) * usize::from(height) * 4, 0);
        chunk(0x2005, &data)
    };
    assert!(parse(&file(1, 32, &[image(), raw(4096, 1)])).is_ok());
    assert!(parse(&file(1, 32, &[image(), raw(1, 4096)])).is_ok());
    refused(
        &file(1, 32, &[image(), raw(4097, 1)]),
        "aseprite cel size 4097 by 1 is outside the limits",
    );
    refused(
        &file(1, 32, &[image(), raw(1, 4097)]),
        "aseprite cel size 1 by 4097 is outside the limits",
    );
}

fn stored_zeros(length: usize) -> Vec<u8> {
    let mut data = vec![0x78, 0x01];
    let mut left = length;
    loop {
        let block = left.min(65_535);
        left -= block;
        data.push(u8::from(left == 0));
        data.extend((block as u16).to_le_bytes());
        data.extend((!(block as u16)).to_le_bytes());
        data.resize(data.len() + block, 0);
        if left == 0 {
            break;
        }
    }
    let sum = (length % 65_521) as u32;
    data.extend((sum << 16 | 1).to_be_bytes());
    data
}

#[test]
fn unpacked_cels_of_16_megabytes() {
    let zlib = [120, 156, 99, 0, 0, 0, 1, 0, 1];
    let chunk_of = |width: u16, height: u16| {
        let mut data = vec![0; 16];
        data[6] = 255;
        data[7] = 2;
        data.extend(width.to_le_bytes());
        data.extend(height.to_le_bytes());
        data.extend(zlib);
        chunk(0x2005, &data)
    };
    let limit = "aseprite cels unpack to more than 16 MB in total";
    let at = parse(&file(1, 32, &[image(), chunk_of(4096, 1024)])).map(drop);
    assert_ne!(at, Err(limit.into()));
    refused(&file(1, 32, &[image(), chunk_of(4096, 1025)]), limit);
    let zeros = |width: u16, height: u16| {
        let mut data = vec![0; 16];
        data[6] = 255;
        data[7] = 2;
        data.extend(width.to_le_bytes());
        data.extend(height.to_le_bytes());
        data.extend(stored_zeros(usize::from(width) * usize::from(height)));
        chunk(0x2005, &data)
    };
    let whole = file(1, 8, &[image(), zeros(4096, 4096)]);
    assert!(parse(&whole).is_ok());
    let one_over = file(1, 8, &[image(), zeros(4096, 4096), zeros(1, 1)]);
    refused(&one_over, limit);
}

#[test]
fn composite_of_256_megabytes() {
    let at = frames(4096, 4096, &vec![vec![]; 4]);
    assert_eq!(parse(&at).unwrap().compose_frames(|_, _| ()), Ok(()));
    let one_over = frames(785, 53, &vec![vec![]; 1613]);
    assert_eq!(
        parse(&one_over).unwrap().compose_frames(|_, _| ()),
        Err("aseprite frames composite to more than 256 MB".into())
    );
    let above = frames(4096, 4096, &vec![vec![]; 5]);
    assert_eq!(
        parse(&above).unwrap().compose_frames(|_, _| ()),
        Err("aseprite frames composite to more than 256 MB".into())
    );
}

#[test]
fn drawn_pixels_of_67108864() {
    let square = {
        let mut data = vec![0; 16];
        data[6] = 255;
        data.extend(4096u16.to_le_bytes().repeat(2));
        data.resize(data.len() + (4096 * 4096), 0);
        chunk(0x2005, &data)
    };
    let link = {
        let mut data = vec![0; 16];
        data[6] = 255;
        data[7] = 1;
        data.extend([0, 0]);
        chunk(0x2005, &data)
    };
    let build = |links: usize, extra: bool| {
        let mut all = vec![vec![image(), palette(0, 0), square.clone()]];
        all.extend(vec![vec![link.clone()]; links]);
        if extra {
            all[links].push(cel(0, 1, false, &[0]));
        }
        let mut data = frames(1, 1, &all);
        data[12] = 8;
        data
    };
    let data = build(3, false);
    assert_eq!(parse(&data).unwrap().compose_frames(|_, _| ()), Ok(()));
    let data = build(3, true);
    assert_eq!(
        parse(&data).unwrap().compose_frames(|_, _| ()),
        Err("aseprite cels cover more than 67108864 pixels in total".into())
    );
}

fn pack(data: &[u8], layout: Layout) -> Result<Sheet, String> {
    parse(data)?.make_sprite_sheet("sheet", layout)
}

#[test]
fn frame_side_of_512() {
    let data = frames(1, 1, &[vec![]]);
    let layout = |side| Layout {
        frame_width: Some(side),
        ..Layout::default()
    };
    assert!(pack(&data, layout(512)).is_ok());
    assert_eq!(
        pack(&data, layout(513)).map(drop),
        Err("aseprite frame [513, 1] is too large for pixel art (limit 512)".into())
    );
    let tall = |side| Layout {
        frame_height: Some(side),
        ..Layout::default()
    };
    assert!(pack(&data, tall(512)).is_ok());
    assert_eq!(
        pack(&data, tall(513)).map(drop),
        Err("aseprite frame [1, 513] is too large for pixel art (limit 512)".into())
    );
}

#[test]
fn atlas_side_of_512() {
    let data = frames(1, 1, &[vec![]]);
    let layout = |margin| Layout {
        margin,
        frame_width: Some(2),
        ..Layout::default()
    };
    assert_eq!(pack(&data, layout(255)).unwrap().width, 512);
    let framed = |width, height| {
        let layout = Layout {
            frame_width: Some(width),
            frame_height: Some(height),
            margin: 255,
            ..Layout::default()
        };
        pack(&data, layout).map(|sheet| (sheet.width, sheet.height))
    };
    assert_eq!(framed(2, 2), Ok((512, 512)));
    for (width, height, atlas) in [(3, 2, "513 by 512"), (2, 3, "512 by 513")] {
        assert_eq!(
            framed(width, height),
            Err(format!(
                "aseprite atlas is {atlas}, pixel art is limited to 512"
            ))
        );
    }
    assert_eq!(
        pack(&data, layout(256)).map(drop),
        Err("aseprite atlas is 514 by 513, pixel art is limited to 512".into())
    );
}

#[test]
fn colour_count_of_60() {
    let sheet = |colors: u8| {
        let rgba: Vec<u8> = (0..64).flat_map(|i| [i % colors, 0, 0, 255]).collect();
        let data = file(8, 32, &[image(), cel(0, 8, false, &rgba)]);
        pack(&data, Layout::default()).map(|s| s.palette.len())
    };
    assert_eq!(sheet(60), Ok(61));
    let rgba: Vec<u8> = (0..64).flat_map(|i| [i % 60, 0, 0, 255]).collect();
    let data = file(8, 32, &[image(), cel(0, 8, false, &rgba)]);
    let indices = pack(&data, Layout::default()).unwrap().indices;
    assert!(indices.iter().all(|&i| i != 0));
    assert!(sheet(61).unwrap_err().contains("limit 60"));
}

fn tagged(tags: &[(u16, u16, u16)], count: usize) -> Vec<u8> {
    let mut data = vec![0; 10];
    data[..2].copy_from_slice(&(tags.len() as u16).to_le_bytes());
    for &(from, to, repeats) in tags {
        data.extend(from.to_le_bytes());
        data.extend(to.to_le_bytes());
        data.push(0);
        data.extend(repeats.to_le_bytes());
        data.extend([0; 12]);
    }
    let mut all = vec![vec![]; count];
    all[0].push(chunk(0x2018, &data));
    frames(1, 1, &all)
}

#[test]
fn clip_of_256_frames() {
    let layout = Layout {
        columns: Some(17),
        ..Layout::default()
    };
    let sheet = pack(&tagged(&[(0, 255, 0)], 256), layout).unwrap();
    assert_eq!(sheet.clips[0].frames.len(), 256);
    assert_eq!(
        pack(&tagged(&[(0, 256, 0)], 257), layout).map(drop),
        Err("aseprite tag  needs 257 frames, limit 256".into())
    );
}

#[test]
fn repeated_clip_stops_at_256_frames() {
    let sheet = pack(&tagged(&[(0, 0, 1000)], 1), Layout::default()).unwrap();
    assert_eq!(sheet.clips[0].frames.len(), 256);
}

#[test]
fn clip_without_tags_takes_256_frames() {
    let layout = Layout {
        columns: Some(17),
        ..Layout::default()
    };
    let sheet = pack(&tagged(&[], 257), layout).unwrap();
    assert_eq!(sheet.clips[0].frames.len(), 256);
}

#[test]
fn clips_of_64() {
    for (count, kept) in [(64, 64), (65, 64)] {
        let sheet = pack(&tagged(&vec![(0, 0, 0); count], 1), Layout::default()).unwrap();
        assert_eq!(sheet.clips.len(), kept);
    }
}

#[test]
fn spacing_below_zero_overlaps_the_frames() {
    let rgba: Vec<u8> = [[1, 0, 0, 255]; 16].concat();
    let data = frames(
        4,
        4,
        &[
            vec![image(), cel(0, 4, false, &rgba)],
            vec![cel(0, 4, false, &rgba)],
        ],
    );
    let overlapping = pack(
        &data,
        Layout {
            columns: Some(2),
            spacing: -1,
            ..Layout::default()
        },
    )
    .unwrap();
    assert_eq!(
        (overlapping.width, overlapping.height, overlapping.spacing),
        (7, 4, -1)
    );
    assert!(overlapping.indices.iter().all(|&i| i == 1));
}
