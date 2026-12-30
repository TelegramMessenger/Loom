use std::{path::PathBuf, process::Command};

fn screen(name: &str) -> PathBuf {
    let folder = "../desktop/Tests/LoomDesktopTests/CheckScreens";
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(folder).join(name).with_extension("loom")
}

fn check(name: &str, options: &[&str]) -> (i32, String, String) {
    let output = Command::new(env!("CARGO_BIN_EXE_loom-tools"))
        .arg(screen(name))
        .arg("--check")
        .args(options)
        .output()
        .unwrap();
    let text = |bytes: Vec<u8>| String::from_utf8(bytes).unwrap().trim_end().to_owned();
    (output.status.code().unwrap(), text(output.stdout), text(output.stderr))
}

fn finds(name: &str, expected: &[&str]) {
    let (code, text, _) = check(name, &[]);
    assert_eq!(text.lines().collect::<Vec<_>>(), expected, "{name}");
    assert_eq!(code, i32::from(!expected.is_empty()), "{name}");
}

#[test]
fn one_blank_list_row_frame_is_reported_once() {
    finds("flash", &[
        "flash.loom:6: flashes: row goes blank for one frame and returns unchanged (scroll/list/vstack[0], data mock, step open, frame 13)",
    ]);
    finds("flash-fixed", &[]);
}

#[test]
fn rows_that_grow_later_are_reported() {
    finds("grows", &[
        "grows.loom:8: rows-jump: moves 120 pt at once although nothing moved it (scroll/list/vstack[1]/text, data mock, step open, frame 13)",
        "grows.loom:9: rows-jump: moves 120 pt at once although nothing moved it (scroll/list/vstack[1]/rect, data mock, step open, frame 13)",
    ]);
    finds("grows-fixed", &[]);
}

#[test]
fn an_avatar_that_jumps_while_scrolling_is_reported() {
    finds("avatars", &[
        "avatars.loom:8: rows-jump: moves -80 pt at once although nothing moved it (scroll/list/hstack[0]/circle, data mock, step scroll, frame 107)",
    ]);
    finds("avatars-fixed", &[]);
}

#[test]
fn inserted_revealed_and_reordered_rows_are_not_reported() {
    finds("meant", &[]);
}

#[test]
fn drawing_without_a_change_of_the_picture_is_reported() {
    finds("needless", &[
        "needless.loom:4: needless-drawing: asks for a new frame 15 times in a row although the picture stays the same (vstack/rect, data mock, step open, frame 16)",
    ]);
    finds("ticks", &[
        "ticks.loom:4: needless-drawing: changes 15 times in a row although the picture stays the same (vstack/rect, data mock, step open, frame 16)",
    ]);
    for name in ["needless-fixed", "ticks-fixed", "lively"] {
        finds(name, &[]);
    }
}

#[test]
fn a_loop_that_builds_every_row_is_given_fewer_rows() {
    let (code, text, runs) = check("nested", &["--data", "many"]);
    assert_eq!((code, text.as_str()), (0, ""));
    assert!(runs.starts_with("many: 200 rows, 238 frames"), "{runs}");
}

#[test]
fn unknown_names_and_options_are_refused() {
    for (options, message) in [
        (&["--data", "some"][..], "unknown data some; data: mock, none, one, many"),
        (&["--steps", "jump"], "unknown step jump; steps: open, scroll, resize, close"),
        (&["--find", "unknown-kind"], "unknown finding unknown-kind; findings: rows-jump, flashes, needless-drawing"),
        (&["--json"], "--json needs a value"),
    ] {
        assert_eq!(check("grows", options), (2, String::new(), message.into()));
    }
    assert_eq!(check("grows", &["--shot", "a.png"]).0, 2);
}
