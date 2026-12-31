use super::{
    super::{
        Board, System,
        staged::{Copy, Desk, Picture},
        text::encode_unicode,
        types::{self, CONCEALED, FILE_NAMES, FILE_URL, HTML, PNG, RTF, STRING, URL},
    },
    Fake, board, held, hold,
};

const RICH: &str = "TelegramRichTextMessagePboardType";
const MARKS: [&str; 3] = ["ExcludeClipboardContentFromMonitorProcessing", "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard"];
const SIGNATURE: [u8; 8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

fn desk<'a>(board: &'a Board<Fake>, copy: &'a mut Copy) -> Desk<'a, Fake> {
    Desk { board, cancelled: &|| false, copy }
}

fn another(board: &Board<Fake>, parts: &[(&str, &[u8])]) {
    hold(board, parts);
    board.system.state().sequence += 1;
}

fn theirs(board: &Board<Fake>) {
    another(board, &[("CF_UNICODETEXT", &encode_unicode("theirs"))]);
}

fn takes(board: &Board<Fake>) {
    let text = board.format("CF_UNICODETEXT").unwrap();
    board.system.state().taken = Some(vec![(text, encode_unicode("theirs"))]);
}

fn names(board: &Board<Fake>) -> Vec<String> {
    board.formats()
}

fn marked(board: &Board<Fake>) -> bool {
    held(board, MARKS[0]) == Some(vec![0]) && held(board, MARKS[1]) == Some(vec![0; 4]) && held(board, MARKS[2]) == Some(vec![0; 4])
}

#[test]
fn pasteboard_types_map_to_windows_formats_in_order() {
    assert_eq!(types::formats(STRING), Some(&["CF_UNICODETEXT", "CF_TEXT"][..]));
    assert_eq!(types::formats(PNG), Some(&["PNG", "CF_DIBV5", "CF_DIB"][..]));
    assert_eq!(types::formats("public.jpeg"), Some(&["JFIF", "image/jpeg"][..]));
    assert_eq!(types::format(FILE_URL), Some("CF_HDROP"));
    assert_eq!(types::format(FILE_NAMES), Some("CF_HDROP"));
    assert_eq!(types::format(RICH), Some(RICH));
    assert_eq!(types::kinds("CF_HDROP"), [FILE_NAMES, FILE_URL]);
    assert_eq!(types::kinds("CF_DIBV5"), [PNG]);
    assert_eq!(types::kinds(MARKS[0]), [CONCEALED]);
    assert!(types::kinds(MARKS[1]).is_empty() && types::kinds(MARKS[2]).is_empty());
    for name in ["", "bad\nname", &"a".repeat(256)] {
        assert_eq!(types::format(name), None);
    }
}

#[test]
fn listing_types_reads_nothing() {
    let (board, mut copy) = (board(), Copy::default());
    hold(&board, &[("PNG", &[1]), ("HTML Format", &[1]), (RICH, &[1]), ("CF_HDROP", &[1]), ("Ole Private Data", &[1])]);
    let desk = desk(&board, &mut copy);
    assert_eq!(desk.kinds(), [PNG, HTML, RICH, FILE_NAMES, FILE_URL, "Ole Private Data"]);
    assert!(desk.has_picture() && !desk.has_text());
    assert_eq!(board.system.state().reads, 0);
}

#[test]
fn a_drive_path_does_not_advertise_a_link() {
    let (board, mut copy) = (board(), Copy::default());
    let path = r"C:\Users\A\report.txt";
    another(&board, &[("CF_UNICODETEXT", &encode_unicode(path))]);
    let desk = desk(&board, &mut copy);
    assert_eq!(desk.kinds(), [STRING]);
    assert_eq!(desk.available(&[URL, STRING]), Some(STRING));
    assert_eq!(desk.text(URL), None);
    assert_eq!(desk.text(STRING).as_deref(), Some(path));
}

#[test]
fn format_priority_and_ownership_change() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    desk.declare(&[URL, STRING]);
    desk.add(&[PNG, PNG]);
    assert_eq!(desk.available(&[URL, STRING, PNG]), None);
    assert!(desk.set(URL, Some(b"https://example.org/")));
    assert!(desk.set(STRING, Some(b"website")));
    assert!(desk.set(PNG, Some(&[1, 2, 3])));
    assert!(desk.has_picture());
    assert_eq!(desk.available(&[HTML, PNG, STRING]), Some(PNG));
    assert_eq!(desk.available(&[STRING, URL]), Some(STRING));
    assert_eq!(desk.text(STRING).as_deref(), Some("website"));
    assert_eq!(desk.text(URL).as_deref(), Some("https://example.org/"));
    assert_eq!(desk.data(PNG), Some(vec![1, 2, 3]));
    assert!(!desk.set(STRING, Some(&[0xff])));
    another(&board, &[("CF_UNICODETEXT", &encode_unicode("another app"))]);
    assert!(!desk.set(PNG, Some(&[4])));
    assert_eq!(desk.kinds(), [STRING]);
    assert_eq!(desk.text(STRING).as_deref(), Some("another app"));
    assert!(desk.write(&[(STRING, b"replacement")]));
    assert_eq!(desk.data(PNG), None);
}

#[test]
fn a_concealed_password_carries_the_privacy_marks_in_one_copy() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    desk.declare(&[STRING, CONCEALED]);
    assert!(desk.kinds().contains(&CONCEALED.into()) && marked(&board));
    assert!(desk.set(STRING, Some(b"s3cr3t!")));
    assert_eq!(desk.text(STRING).as_deref(), Some("s3cr3t!"));
    assert!(marked(&board));
    assert!(desk.set(CONCEALED, Some(b"s3cr3t!")));
    assert_eq!(desk.text(STRING).as_deref(), Some("s3cr3t!"));
    assert_eq!(desk.text(CONCEALED).as_deref(), Some("s3cr3t!"));
    assert!(marked(&board));
    another(&board, &[("CF_UNICODETEXT", &encode_unicode("from-manager")), (MARKS[0], &[0])]);
    assert!(desk.kinds().contains(&CONCEALED.into()));
    assert_eq!(desk.text(STRING).as_deref(), Some("from-manager"));
}

#[test]
fn concealed_copies_keep_their_marks_across_failed_writes_and_other_copies() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    let fail = |lost: bool| board.system.state().lost = lost;
    for case in 0..6 {
        assert!(desk.write(&[(STRING, b"open")]));
        assert_eq!(held(&board, MARKS[0]), None);
        match case {
            0 => {
                fail(true);
                desk.declare(&[STRING, CONCEALED]);
            }
            1 => {
                desk.declare(&[STRING]);
                fail(true);
                desk.add(&[CONCEALED]);
            }
            2 => {
                desk.declare(&[STRING]);
                fail(true);
                assert!(!desk.set(CONCEALED, Some(b"s3cr3t!")));
            }
            3 => {
                desk.declare(&[STRING, CONCEALED]);
                another(&board, &[]);
            }
            4 => {
                desk.declare(&[STRING]);
                another(&board, &[]);
                desk.add(&[CONCEALED]);
            }
            _ => {
                another(&board, &[]);
                fail(true);
                assert!(!desk.set(CONCEALED, Some(b"s3cr3t!")));
            }
        }
        fail(false);
        assert!(desk.set(STRING, Some(b"s3cr3t!")), "case {case}");
        assert_eq!(desk.text(STRING).as_deref(), Some("s3cr3t!"));
        assert!(marked(&board), "case {case}");
    }
    desk.declare(&[STRING]);
    fail(true);
    desk.add(&[CONCEALED]);
    fail(false);
    desk.add(&[CONCEALED]);
    assert_eq!(held(&board, MARKS[0]), Some(vec![0]));
}

#[test]
fn one_copy_is_one_change_with_all_its_formats_and_falls_back_to_plain_text() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    let parts: [(&str, &[u8]); 3] = [(HTML, b"<b>hi</b>"), (RTF, b"rtf"), (STRING, b"hi")];
    let concealed = [&parts[..], &[(CONCEALED, b"hi")]].concat();
    let plain = ["HTML Format", "Rich Text Format", "CF_UNICODETEXT"];
    let marks = [&MARKS[..], &plain[..], &[CONCEALED]].concat();
    for (contents, formats) in [(&parts[..], &plain[..]), (&concealed[..], &marks[..])] {
        let count = board.sequence();
        assert!(desk.write(contents));
        assert_eq!(board.sequence(), count + 1);
        assert_eq!(names(&board), formats);
        assert_eq!(desk.text(STRING).as_deref(), Some("hi"));
        assert_eq!(desk.text(HTML).as_deref(), Some("<b>hi</b>"));
    }
    assert!(!desk.write(&[(URL, b"javascript:alert(1)"), (STRING, b"text")]));
    assert_eq!(names(&board), ["CF_UNICODETEXT"]);
    board.system.state().fails = board.format("Rich Text Format");
    assert!(desk.write(&parts));
    assert_eq!(names(&board), ["CF_UNICODETEXT"]);
    assert_eq!(desk.text(STRING).as_deref(), Some("hi"));
    board.system.state().fails = None;
    let count = board.sequence();
    assert!(desk.write(&[(STRING, b"next")]));
    assert_eq!(board.sequence(), count + 1);
    board.system.state().contention = usize::MAX;
    assert!(!desk.write(&parts));
    board.system.state().contention = 0;
    assert_eq!(desk.text(STRING).as_deref(), Some("next"));
    assert!(!names(&board).contains(&"HTML Format".into()));
}

#[test]
fn a_plain_copy_after_a_concealed_one_and_another_program_has_no_marks() {
    for adds in [false, true] {
        let (board, mut copy) = (board(), Copy::default());
        let mut desk = desk(&board, &mut copy);
        desk.declare(&[STRING, CONCEALED]);
        assert!(desk.set(STRING, Some(b"s3cr3t!")));
        another(&board, &[]);
        if adds {
            desk.add(&[STRING]);
        }
        assert!(desk.set(STRING, Some(b"open")));
        assert_eq!(names(&board), ["CF_UNICODETEXT"]);
    }
}

#[test]
fn the_rest_of_a_copy_never_replaces_the_copy_of_another_program() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    for kinds in [&[STRING][..], &[STRING, CONCEALED]] {
        desk.declare(kinds);
        assert!(desk.set(STRING, Some(b"ours")));
        theirs(&board);
        desk.add(&[RICH]);
        assert!(!desk.set(RICH, Some(&[1])));
        assert!(!desk.set(STRING, None));
        assert_eq!(names(&board), ["CF_UNICODETEXT"]);
        assert!(desk.set(STRING, Some(b"ours")));
        assert!(desk.set(RICH, Some(&[1])));
        theirs(&board);
        assert!(!desk.set(STRING, Some(b"ours")));
        assert!(!desk.set(CONCEALED, Some(b"s3cr3t!")));
        assert_eq!(desk.text(STRING).as_deref(), Some("theirs"));
        assert!(desk.set(STRING, Some(b"s3cr3t!")));
        assert!(marked(&board) && names(&board).contains(&"CF_UNICODETEXT".into()));
        assert!(desk.write(&[(STRING, b"open")]));
        assert_eq!(names(&board), ["CF_UNICODETEXT"]);
    }
}

#[test]
fn a_copy_made_while_ours_waits_for_the_clipboard_is_kept() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    for part in 0..4 {
        assert!(desk.write(&[(STRING, b"ours")]));
        takes(&board);
        match part {
            0 => assert!(!desk.set(HTML, Some(b"<b>ours</b>"))),
            1 => assert!(!desk.set(CONCEALED, Some(b"s3cr3t!"))),
            2 => assert!(!desk.set(STRING, None)),
            _ => assert_eq!(desk.add(&[CONCEALED]), board.sequence()),
        }
        assert_eq!(names(&board), ["CF_UNICODETEXT"], "part {part}");
        assert_eq!(desk.text(STRING).as_deref(), Some("theirs"));
        assert!(!desk.set(HTML, Some(b"<b>ours</b>")));
        assert_eq!(desk.text(STRING).as_deref(), Some("theirs"));
    }
    takes(&board);
    desk.declare(&[]);
    assert!(names(&board).is_empty());
    assert!(desk.write(&[(STRING, b"ours")]));
    assert_eq!(desk.text(STRING).as_deref(), Some("ours"));
    assert!(desk.set(STRING, Some(b"again")));
    assert_eq!(desk.text(STRING).as_deref(), Some("again"));
    assert!(desk.write_files(&["file:///C:/ours.txt"], &[]));
    assert_eq!(names(&board), ["CF_HDROP"]);
}

#[test]
fn marks_that_are_already_there_are_not_written_again() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    desk.declare(&[STRING, CONCEALED]);
    assert!(desk.set(STRING, Some(b"s3cr3t!")));
    let count = board.sequence();
    assert_eq!(desk.add(&[CONCEALED]), count);
    assert_eq!(desk.text(STRING).as_deref(), Some("s3cr3t!"));
}

#[test]
fn added_types_keep_the_staged_text_and_the_formats_of_the_app() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    let (reference, payload) = ("TelegramRichTextMessageRefPboardType", b"{\"text\":\"hi\"}");
    assert!(desk.write(&[(STRING, b"hi")]));
    desk.add(&[RICH]);
    assert!(desk.set(RICH, Some(payload)));
    desk.add(&[reference]);
    assert!(desk.set(reference, Some(b"msg-42")));
    assert_eq!(desk.text(STRING).as_deref(), Some("hi"));
    assert_eq!(desk.data(RICH).as_deref(), Some(&payload[..]));
    assert_eq!(desk.data(reference).as_deref(), Some(&b"msg-42"[..]));
    assert_eq!(desk.available(&[RICH, STRING]), Some(RICH));
    for name in ["", "bad\nname", &"a".repeat(256)] {
        assert!(!desk.set(name, Some(&[1])));
    }
    another(&board, &[("CF_UNICODETEXT", &encode_unicode("other app"))]);
    assert_eq!(desk.text(STRING).as_deref(), Some("other app"));
    assert_eq!(desk.data(RICH), None);
}

#[test]
fn a_read_is_dropped_when_another_copy_arrives_between_two_formats() {
    let (board, mut copy) = (board(), Copy::default());
    another(&board, &[("CF_DIB", &[1, 2, 3])]);
    board.system.state().changes_when_read = true;
    let desk = desk(&board, &mut copy);
    assert_eq!(desk.data(PNG), None);
    assert_eq!(desk.bitmap(), Some(None));
    another(&board, &[("CF_HDROP", &[1])]);
    assert_eq!(desk.items(), Default::default());
}

#[test]
fn file_items_and_a_mixed_copy() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    let paths = [r"C:\folder\a #1", r"D:\東京\b", r"\\host\共享\two.txt", "\\\\host\\\u{0301}share\\\u{0308}e\u{0301}.txt"];
    let addresses = ["file:///C:/folder/a%20%231", "file:///D:/%E6%9D%B1%E4%BA%AC/b", "file:////host/%E5%85%B1%E4%BA%AB/two.txt", "file:////host/%CC%81share/%CC%88e%CC%81.txt"];
    assert!(desk.write_files(&addresses, &[]));
    assert!(desk.set(STRING, Some(b"caption")));
    assert_eq!(desk.files().as_deref(), Some(&paths.map(String::from)[..]));
    assert_eq!(desk.items().1, addresses);
    assert_eq!(desk.text(FILE_URL).as_deref(), Some(addresses[0]));
    assert_eq!(desk.available(&[PNG, FILE_NAMES, STRING]), Some(FILE_NAMES));
    assert_eq!(desk.available(&[STRING, FILE_URL]), Some(STRING));
    assert!(desk.write(&[(STRING, b"clear")]));
    assert_eq!(desk.files(), None);
}

#[test]
fn a_file_list_refuses_device_paths_and_reads_narrow_lists_in_the_system_code_page() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    assert!(!desk.write_files(&["file:///C:/NUL", "file:///C:/folder/COM1.txt", "file://host/pipe/a"], &[]));
    let mut narrow = vec![0; 20];
    narrow[0] = 20;
    narrow.extend_from_slice(b"C:\\caf\xe9\0C:\\NUL\0D:\\b\0\0");
    another(&board, &[("CF_HDROP", &narrow)]);
    assert_eq!(desk.files(), Some(vec![r"D:\b".into()]));
    board.system.state().page = true;
    assert_eq!(desk.files(), Some(vec![r"C:\café".into(), r"D:\b".into()]));
}

#[test]
fn a_picture_is_copied_as_png_and_as_a_bitmap_and_stays_when_text_is_added() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    let pixels = [0, 0, 0, 0, 255, 0, 0, 255];
    assert!(desk.set(STRING, Some(b"old")));
    assert!(desk.write_files(&[], &[Picture { width: 2, height: 1, premultiplied: Some(&pixels) }]));
    let expected = desk.data(PNG).unwrap();
    assert_eq!(expected[..8], SIGNATURE);
    let plain = held(&board, "CF_DIB").unwrap();
    assert_eq!(plain.len(), 48);
    assert_eq!(plain[40..], [0, 0, 0, 0, 0, 0, 255, 255]);
    assert_eq!(held(&board, "CF_DIBV5"), None);
    assert_eq!(desk.text(STRING), None);
    let revision = board.sequence();
    assert!(desk.set(STRING, Some(b"caption")));
    assert_eq!(board.sequence(), revision + 1);
    assert_eq!(desk.data(PNG), Some(expected));
    assert_eq!(held(&board, "CF_DIB"), Some(plain));
}

#[test]
fn files_pictures_and_both_together_are_written() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    let (address, pixels) = ("file:///C:/folder/a", [1, 2, 3, 255]);
    let picture = || [Picture { width: 1, height: 1, premultiplied: Some(&pixels) }];
    assert!(desk.write_files(&[address], &[]));
    assert_eq!(desk.data(PNG), None);
    assert_eq!(desk.files(), Some(vec![r"C:\folder\a".into()]));
    assert!(desk.write_files(&[], &picture()));
    assert_eq!(desk.files(), None);
    assert!(desk.data(PNG).is_some());
    assert!(desk.write_files(&[address], &picture()));
    assert!(desk.set(STRING, Some(b"caption")));
    assert_eq!(desk.files(), Some(vec![r"C:\folder\a".into()]));
    assert!(desk.data(PNG).is_some());
    assert_eq!(desk.text(STRING).as_deref(), Some("caption"));
}

#[test]
fn an_unreadable_or_oversized_picture_leaves_the_clipboard_alone() {
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    assert!(desk.write_files(&["file:///C:/folder/a"], &[]));
    let count = board.sequence();
    assert!(!desk.write_files(&[], &[Picture { width: 1, height: 1, premultiplied: None }]));
    assert!(!desk.write_files(&[], &[Picture { width: 4097, height: 4096, premultiplied: Some(&[]) }]));
    assert_eq!(board.sequence(), count);
    assert_eq!(desk.files(), Some(vec![r"C:\folder\a".into()]));
}

#[test]
fn a_plain_bitmap_is_read_as_png_and_the_bitmap_with_transparency_wins() {
    let (board, mut copy) = (board(), Copy::default());
    let desk = desk(&board, &mut copy);
    let flat = super::super::bitmap::write_bitmap(1, 1, &[255, 127, 127, 255]).unwrap();
    let words: [u32; 14] = [124, 1, u32::MAX, 0x0020_0001, 3, 4, 0, 0, 0, 0, 0x00ff_0000, 0x0000_ff00, 0x0000_00ff, 0xff00_0000];
    let deep = [words.iter().flat_map(|word| word.to_le_bytes()).collect(), vec![0; 68], vec![0, 0, 255, 128]].concat();
    let pixels = |png: Vec<u8>| image::load_from_memory(&png).unwrap().to_rgba8().into_raw();
    another(&board, &[("CF_DIBV5", &deep)]);
    assert_eq!(desk.available(&[STRING, PNG]), Some(PNG));
    assert_eq!(pixels(desk.data(PNG).unwrap()), [255, 0, 0, 128]);
    assert_eq!(desk.bitmap(), Some(Some(deep.clone())));
    for parts in [[("CF_DIBV5", &deep[..]), ("CF_DIB", &flat[..])], [("CF_DIB", &flat[..]), ("CF_DIBV5", &deep[..])]] {
        another(&board, &parts);
        assert_eq!(pixels(desk.data(PNG).unwrap()), [255, 0, 0, 128]);
    }
    for encoded in [&[0xff, 0, 0xab][..], &SIGNATURE] {
        another(&board, &[("CF_DIB", &flat), ("CF_DIBV5", &deep), ("PNG", encoded)]);
        assert_eq!(desk.data(PNG).as_deref(), Some(encoded));
        assert_eq!(desk.bitmap(), None);
    }
    another(&board, &[("CF_DIB", &flat)]);
    assert_eq!(pixels(desk.data(PNG).unwrap()), [255, 127, 127, 255]);
    another(&board, &[("CF_DIB", &[1, 2, 3])]);
    assert_eq!(desk.data(PNG), None);
    assert_eq!(desk.bitmap(), Some(Some(vec![1, 2, 3])));
}

#[test]
fn links_are_checked_before_they_are_copied_or_pasted() {
    for good in ["https://example.org/", "http://a", "tg://resolve?domain=a", "mailto:a@b.c", "tel:+123", "HTTPS://user@host:8/p?q#f"] {
        assert_eq!(types::link(good), Some(good));
    }
    for bad in ["", "javascript:alert(1)", "file:///C:/a", "https://", "http:///path", "mailto:", "tel:?x", "https://a b", "https://a\u{7f}", "example.org", &format!("https://a/{}", "x".repeat(8192))] {
        assert_eq!(types::link(bad), None, "{bad:?}");
    }
    let (board, mut copy) = (board(), Copy::default());
    let mut desk = desk(&board, &mut copy);
    another(&board, &[("UniformResourceLocatorW", &encode_unicode(" https://example.org/a \r\n"))]);
    assert_eq!(desk.text(URL).as_deref(), Some("https://example.org/a"));
    another(&board, &[("UniformResourceLocatorW", &encode_unicode("javascript:alert(1)"))]);
    assert_eq!(desk.text(URL), None);
    assert!(!desk.set(URL, Some(b"javascript:alert(1)")));
}

#[test]
fn narrow_text_is_read_in_the_system_code_page_when_it_is_not_utf8() {
    let (board, mut copy) = (board(), Copy::default());
    let desk = desk(&board, &mut copy);
    another(&board, &[("CF_TEXT", b"caf\xe9\0")]);
    assert_eq!(desk.text(STRING), None);
    board.system.state().page = true;
    assert_eq!(desk.text(STRING).as_deref(), Some("café"));
    another(&board, &[("CF_TEXT", b"A\r\nB\0")]);
    assert_eq!(desk.text(STRING).as_deref(), Some("A\nB"));
}
