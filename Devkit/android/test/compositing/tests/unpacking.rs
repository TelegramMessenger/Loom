#[path = "../../../host/src/unpacking.rs"]
mod unpacking;

use std::{env, fs, path::PathBuf, process};
use tar::{Builder, EntryType, Header};

const FILES: usize = 1_500;

fn content(number: usize) -> Vec<u8> {
    (0..number * 7 % 9_001).map(|place| (place * 31 + number) as u8).collect()
}

fn name(number: usize) -> String {
    format!("{}.bundle/{}/{number}", number % 40, "long-".repeat(number % 30))
}

fn archive() -> Vec<u8> {
    let mut made = Builder::new(Vec::new());
    for number in 0..FILES {
        let content = content(number);
        let mut header = Header::new_gnu();
        header.set_entry_type(EntryType::Regular);
        header.set_mode(0o644);
        header.set_size(content.len() as u64);
        made.append_data(&mut header, name(number), content.as_slice()).unwrap();
        if number % 5 == 0 {
            header.set_entry_type(EntryType::Link);
            header.set_size(0);
            made.append_link(&mut header, format!("links/{number}"), name(number)).unwrap();
        }
    }
    made.into_inner().unwrap()
}

fn folder(name: &str) -> PathBuf {
    let folder = env::temp_dir().join(format!("loom-unpacking-{name}-{}", process::id()));
    fs::create_dir_all(&folder).unwrap();
    folder
}

#[test]
fn every_file_is_unpacked_with_its_own_content() {
    let folder = folder("all");
    unpacking::unpack(&archive(), &folder).unwrap();
    for number in 0..FILES {
        assert_eq!(fs::read(folder.join(name(number))).unwrap(), content(number), "{number}");
        if number % 5 == 0 {
            assert_eq!(fs::read(folder.join("links").join(number.to_string())).unwrap(), content(number), "{number}");
        }
    }
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn an_archive_that_ends_early_is_an_error() {
    let folder = folder("short");
    let archive = archive();
    assert!(unpacking::unpack(&archive[..archive.len() / 2], &folder).is_err());
    fs::remove_dir_all(folder).unwrap();
}

#[test]
fn a_file_that_one_worker_cannot_write_is_an_error() {
    let archive = archive();
    for number in [0, 1, 700, FILES - 1] {
        let folder = folder(&format!("blocked-{number}"));
        fs::create_dir_all(folder.join(name(number)).join("other")).unwrap();
        assert!(unpacking::unpack(&archive, &folder).is_err(), "{number}");
        fs::remove_dir_all(folder).unwrap();
    }
}
