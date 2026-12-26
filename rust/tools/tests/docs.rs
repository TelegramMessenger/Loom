#![forbid(unsafe_code)]

use loom_tools::docs::pages;

#[test]
fn long_rows_keep_whole_characters_and_reopen_code_fences() {
    let row = "e\u{301}👩🏽‍💻".repeat(15);
    let pieces = pages(&row, 37);
    assert_eq!(pieces.concat(), row);
    assert!(pieces.iter().all(|s| !s.is_empty()
        && s.len() <= 37
        && s.replace("e\u{301}", "").replace("👩🏽‍💻", "").is_empty()));
    assert_eq!(
        pages(&format!("```loom\r\n{row}\r\n```"), 49),
        pieces
            .iter()
            .map(|s| format!("```loom\n{s}\n```"))
            .collect::<Vec<_>>()
    );
    assert_eq!(
        pages("1234567890\n1234567\nend", 16),
        ["1234567890", "1234567\nend"]
    );
}

#[test]
fn fence_markers_do_not_hide_content_at_page_boundaries() {
    let row = format!("{} ```", "x".repeat(987));
    let parts = pages(&format!("```loom\n{row}\n```"), 1000);
    assert_eq!(parts.len(), 2);
    assert!(
        parts
            .iter()
            .all(|s| s.lines().filter(|line| line.starts_with("```")).count() == 2)
    );
    let accent = format!("e{}", "\u{301}".repeat(496));
    let block = format!("```loom\n{accent}\n```");
    let parts = pages(&block, 1000);
    assert!(parts.iter().all(|s| s.len() <= 1000));
    assert_eq!(parts.join("\n"), block);
    assert_eq!(pages(&format!("{accent}end"), 500), [accent, "end".into()]);
}
