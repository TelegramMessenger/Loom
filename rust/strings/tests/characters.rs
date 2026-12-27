use loom_strings::{characters, splits_between};

fn check(parts: &[&str]) {
    assert_eq!(characters(&parts.concat()).collect::<Vec<_>>(), parts);
}

#[test]
fn a_letter_keeps_its_marks() {
    check(&["e\u{301}", "x"]);
    check(&["น้ำ", "ใ", "จ"]);
    check(&["বাং", "লা"]);
    check(&["த", "மி", "ழ்"]);
    check(&["\u{304b}\u{3099}", "\u{304b}"]);
}

#[test]
fn letters_of_a_syllable_are_one() {
    check(&["\u{1100}\u{1161}\u{11a8}", "\u{1100}\u{1161}"]);
    check(&["\u{ac00}\u{11a8}", "\u{ac01}", "\u{1100}\u{ac00}"]);
    check(&["\u{ac01}", "\u{1161}"]);
}

#[test]
fn a_linker_joins_two_consonants() {
    check(&["क्ष", "त्रि", "य"]);
    check(&["क\u{94d}\u{200d}ष", "क\u{94d}\u{200c}", "ष"]);
    check(&["का\u{94d}", "क"]);
    check(&["\u{1000}\u{1039}", "\u{1000}"]);
}

#[test]
fn pictures_join_and_flags_go_in_pairs() {
    check(&["👩\u{200d}👩\u{200d}👧", "👍🏽", "❤\u{fe0f}"]);
    check(&["👩\u{200d}\u{200d}", "👧"]);
    check(&["👩\u{200d}", "a"]);
    check(&["🇷🇺", "🇮🇹", "🇫"]);
    check(&["🇷\u{301}", "🇺"]);
}

#[test]
fn controls_stand_alone() {
    check(&["a", "\r\n", "\n", "\r", "\u{301}"]);
    check(&["a", "\u{200e}", "\u{301}"]);
    check(&["\u{600}1", "\u{ad}"]);
    check(&[]);
}

#[test]
fn letters_that_always_split_split_in_every_text() {
    let letters = [
        'a', '\r', '\n', 'й', '\u{301}', '\u{200d}', '👩', '🇷', '\u{1100}', '\u{1161}', '가', '각', '\u{11a8}', 'क',
        '\u{94d}', 'ា', '\u{600}',
    ];
    for before in letters {
        for after in letters {
            for start in ["", "a", "🇷", "क\u{94d}", "👩\u{200d}"] {
                let text = format!("{start}{before}{after}");
                let edge = text.len() - after.len_utf8();
                let mut end = 0;
                let has_edge = characters(&text).any(|character| {
                    end += character.len();
                    end == edge
                });
                assert!(!splits_between(before, after) || has_edge, "{text:?}");
            }
        }
    }
    for (before, after) in [
        ('м', 'и'),
        ('각', '가'),
        ('a', ' '),
        ('т', '\n'),
        ('\n', 'м'),
        ('\r', 'a'),
        ('|', '👋'),
        ('👋', ' '),
        ('©', '2'),
        ('\u{947}', ' '),
        ('न', 'म'),
        (' ', 'द'),
        ('\u{200e}', '\u{301}'),
    ] {
        assert!(splits_between(before, after), "{before:?} {after:?}");
    }
}
