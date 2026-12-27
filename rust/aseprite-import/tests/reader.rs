#![forbid(unsafe_code)]

use loom_aseprite_import::{Layout, parse, parse_with};

const ABCD: &[u8] = include_bytes!("../../../Tests/Fixtures/aseprite/abcd.aseprite");
const TAGS: &[u8] = include_bytes!("../../../Tests/Fixtures/aseprite/tags3.aseprite");

#[test]
fn real_indexed_and_animated_files() {
    let d = parse(ABCD).unwrap();
    assert_eq!((d.width(), d.height(), d.depth()), (32, 32, 8));
    assert_eq!(d.layers().len(), 4);
    let s = d.make_sprite_sheet("abcd", Layout::default()).unwrap();
    assert_eq!(s.palette.len(), 5);
    assert_eq!(s.indices.len(), 1024);
    assert_eq!(s.clips[0].fps, 0.0);
    let d = parse(TAGS).unwrap();
    assert_eq!(d.frames().len(), 12);
    let s = d.make_sprite_sheet("tags", Layout::default()).unwrap();
    assert_eq!((s.width, s.height, s.columns), (12, 16, 3));
    assert_eq!(s.clips[0].frames, [0, 1, 2, 3]);
    assert_eq!(s.clips[1].frames, [7, 6, 5, 4]);
    assert_eq!(s.clips[2].frames, [8, 9, 10, 11, 10, 9]);
    assert_eq!(s.clips[2].fps, 10.0);
}

#[test]
fn sizes_are_checked_before_allocation() {
    for end in 0..ABCD.len() {
        assert!(parse(&ABCD[..end]).is_err());
    }
    let mut file = TAGS.to_vec();
    file[8..10].copy_from_slice(&4097u16.to_le_bytes());
    assert_eq!(
        parse(&file).unwrap_err(),
        "aseprite canvas is 4097 by 4, limit 4096"
    );
    file[8..10].copy_from_slice(&4096u16.to_le_bytes());
    file[10..12].copy_from_slice(&4096u16.to_le_bytes());
    let doc = parse(&file).unwrap();
    assert_eq!(
        doc.compose_frames(|_, _| panic!()).unwrap_err(),
        "aseprite frames composite to more than 256 MB"
    );
    assert!(doc.make_sprite_sheet("x", Layout::default()).is_err());
    let doc = parse(TAGS).unwrap();
    for layout in [
        Layout {
            columns: Some(0),
            ..Layout::default()
        },
        Layout {
            spacing: isize::MAX,
            ..Layout::default()
        },
        Layout {
            margin: isize::MAX,
            ..Layout::default()
        },
    ] {
        assert!(doc.make_sprite_sheet("x", layout).is_err());
    }
}

#[test]
fn one_byte_order_mark_in_front_of_a_name_is_dropped() {
    for (written, read) in [
        ("\u{feff}n", "n"),
        ("n\u{feff}m", "n\u{feff}m"),
        ("\u{feff}\u{feff}n", "\u{feff}n"),
        ("\u{feff}", ""),
    ] {
        let mut chunk = vec![0; 18];
        chunk[0] = 1;
        chunk[16..18].copy_from_slice(&(written.len() as u16).to_le_bytes());
        chunk[12] = 255;
        chunk.extend(written.as_bytes());
        let mut file = TAGS[..128].to_vec();
        file[6..8].copy_from_slice(&1u16.to_le_bytes());
        let size = 16 + 6 + chunk.len();
        file.extend((size as u32).to_le_bytes());
        file.extend(0xf1fau16.to_le_bytes());
        file.extend([1, 0, 100, 0, 0, 0, 1, 0, 0, 0]);
        file.extend((chunk.len() as u32 + 6).to_le_bytes());
        file.extend(0x2004u16.to_le_bytes());
        file.extend(chunk);
        let whole = file.len() as u32;
        file[..4].copy_from_slice(&whole.to_le_bytes());
        assert_eq!(parse(&file).unwrap().layers()[0].name, read);
    }
}

#[test]
fn a_linked_cel_takes_the_first_cel_of_its_layer() {
    let cel = |kind: u8, rest: &[u8]| {
        let mut data = vec![0; 16];
        data[6] = 255;
        data[7] = kind;
        data.extend(rest);
        data
    };
    let layer = [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 0, 0];
    let mut file = TAGS[..128].to_vec();
    file[6..8].copy_from_slice(&2u16.to_le_bytes());
    for (number, value) in [(8u16, 1u16), (10, 1), (12, 32)] {
        file[usize::from(number)..usize::from(number) + 2].copy_from_slice(&value.to_le_bytes());
    }
    let first = cel(0, &[1, 0, 1, 0, 9, 0, 0, 255]);
    let second = cel(0, &[1, 0, 1, 0, 0, 9, 0, 255]);
    let linked = cel(1, &[0, 0]);
    for chunks in [
        vec![(0x2004u16, &layer[..]), (0x2005, &first), (0x2005, &second)],
        vec![(0x2005, &linked[..])],
    ] {
        let size: usize = 16 + chunks.iter().map(|(_, data)| data.len() + 6).sum::<usize>();
        file.extend((size as u32).to_le_bytes());
        file.extend(0xf1fau16.to_le_bytes());
        file.extend((chunks.len() as u16).to_le_bytes());
        file.extend([100, 0, 0, 0]);
        file.extend((chunks.len() as u32).to_le_bytes());
        for (kind, data) in chunks {
            file.extend((data.len() as u32 + 6).to_le_bytes());
            file.extend(kind.to_le_bytes());
            file.extend(data);
        }
    }
    let whole = file.len() as u32;
    file[..4].copy_from_slice(&whole.to_le_bytes());
    let mut frames = Vec::new();
    parse(&file)
        .unwrap()
        .compose_frames(|_, canvas| frames.push(canvas.to_vec()))
        .unwrap();
    assert_eq!(frames[1], [0x0900_00ff]);
}

#[test]
fn unpacked_cels_of_the_right_length_are_used_and_others_are_unpacked_again() {
    let chunk = |kind: u16, data: &[u8]| {
        let mut chunk = (data.len() as u32 + 6).to_le_bytes().to_vec();
        chunk.extend(kind.to_le_bytes());
        chunk.extend(data);
        chunk
    };
    let layer = chunk(
        0x2004,
        &[1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 0, 0],
    );
    let mut data = vec![0; 16];
    data[6] = 255;
    data[7] = 2;
    data.extend([1, 0, 1, 0]);
    data.extend([
        0x78, 1, 1, 4, 0, 0xfb, 0xff, 9, 0, 0, 255, 0x01, 0x27, 0x01, 0x09,
    ]);
    let mut file = TAGS[..128].to_vec();
    for (at, value) in [(6usize, 1u16), (8, 1), (10, 1), (12, 32)] {
        file[at..at + 2].copy_from_slice(&value.to_le_bytes());
    }
    let chunks = [layer, chunk(0x2005, &data)].concat();
    file.extend((chunks.len() as u32 + 16).to_le_bytes());
    file.extend([0xfa, 0xf1, 2, 0, 100, 0, 0, 0, 2, 0, 0, 0]);
    file.extend(chunks);
    let whole = file.len() as u32;
    file[..4].copy_from_slice(&whole.to_le_bytes());
    let pixel = |held: &[&[u8]]| {
        parse_with(&file, held).unwrap().frames()[0].cels[0]
            .pixels
            .to_vec()
    };
    assert_eq!(pixel(&[]), [9, 0, 0, 255]);
    assert_eq!(pixel(&[&[1, 2, 3, 4]]), [1, 2, 3, 4]);
    assert_eq!(pixel(&[&[1, 2, 3]]), [9, 0, 0, 255]);
    assert_eq!(pixel(&[&[]]), [9, 0, 0, 255]);
}
