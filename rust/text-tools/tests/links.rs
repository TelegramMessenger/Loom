use loom_text_tools::{has_complete_tail, links};

fn units(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

fn found(text: &str) -> Vec<String> {
    let text = units(text);
    links(&text).into_iter().map(|range| String::from_utf16(&text[range]).unwrap()).collect()
}

#[test]
fn finds_addresses_whole_and_leaves_sentence_marks_out() {
    let cases: [(&str, &[&str]); 16] = [
        ("see http://example.com/a/b?c=d&e=f#g now", &["http://example.com/a/b?c=d&e=f#g"]),
        ("смотриhttps://example.com/путь", &["https://example.com/путь"]),
        ("(see https://en.wikipedia.org/wiki/Swift_(language))", &["https://en.wikipedia.org/wiki/Swift_(language)"]),
        ("https://example.com/a, https://example.com/b!", &["https://example.com/a", "https://example.com/b"]),
        ("example.com/page\u{61F}", &["example.com/page"]),
        ("example.com:8080/x and example.com:soon", &["example.com:8080/x", "example.com"]),
        ("EXAMPLE.COM Example.De wait...example.com", &["EXAMPLE.COM", "example.com"]),
        ("www.example.unknownzone/a", &["www.example.unknownzone/a"]),
        ("report.pdf README.md version 1.2.3 at 10.am", &[]),
        ("https:// example x://example.com ftp:/a.com", &["a.com"]),
        ("first.last+tag@example.com", &["first.last+tag@example.com"]),
        ("mailto:a@b.com,c@d.org?subject=x", &["mailto:a@b.com,c@d.org?subject=x"]),
        ("mailto:nobody (example.com)", &["example.com"]),
        ("1@2.3 1.2 10:30", &["1@2.3"]),
        ("https://[::1]/path", &["https://[::1]/path"]),
        ("a@", &[]),
    ];
    for (text, expected) in cases {
        assert_eq!(found(text), expected, "{text}");
    }
}

#[test]
fn reads_other_alphabets_and_counts_utf16_units() {
    let cases: [(&str, &[&str]); 8] = [
        ("пример.рф/страница", &["пример.рф/страница"]),
        ("詳見example.com", &["example.com"]),
        ("詳見𐓘𐓻𐓣.com", &["𐓘𐓻𐓣.com"]),
        ("か\u{3099}.jp", &["か\u{3099}.jp"]),
        ("\u{308}example.com example.\u{308}com cafe\u{FE0F}.com", &["example.com"]),
        ("سلام.السعودية", &["سلام.السعودية"]),
        ("उदाहरण.भारत", &["उदाहरण.भारत"]),
        ("٣.com", &["٣.com"]),
    ];
    for (text, expected) in cases {
        assert_eq!(found(text), expected, "{text}");
    }
    assert_eq!(links(&units("🌍 (bu\u{308}cher.de/docs) a.de")), [4..19, 21..25]);
}

#[test]
fn damaged_and_huge_texts_end() {
    let halves = [0xD83D, 97, 46, 99, 111, 109, 0xDC4D, 46, 0xD800, 32, 98, 46, 100, 101];
    assert_eq!(links(&halves), [1..6, 10..14]);
    for part in ["a.", "a@", "a+", "a例.", "(https://a.com/", "mailto:(", "mailto:a@b.com,", ".", ":", "\u{301}."] {
        let text = units(&part.repeat(100_000));
        assert!(links(&text).iter().all(|link| link.start < link.end && link.end <= text.len()), "{part}");
    }
}

#[test]
fn a_complete_tail_ends_with_its_link() {
    let text = units("ton://a/(b), c) x");
    assert!(has_complete_tail(&text, 0..11));
    assert!(!has_complete_tail(&text, 0..12));
    assert!(!has_complete_tail(&text, 0..17));
    assert!(!has_complete_tail(&text, 0..99));
}

#[test]
fn the_links_are_those_that_swift_found() {
    for line in include_str!("links.txt").lines() {
        let (expected, text) = line.split_once('|').unwrap();
        let found: Vec<_> = links(&units(text)).iter().map(|link| format!("{}-{}", link.start, link.end)).collect();
        assert_eq!(found.join(" "), expected, "{text}");
    }
}
