use loom_spelling::{Script, words};

fn shown(text: &str) -> Vec<String> {
    let letters: Vec<u16> = text.encode_utf16().collect();
    words(&letters, 0..letters.len())
        .into_iter()
        .map(|word| String::from_utf16(&letters[word.range]).unwrap())
        .collect()
}

#[test]
fn words_are_whole_and_of_one_script() {
    assert_eq!(shown("hello, (wrold)"), ["hello", "wrold"]);
    assert_eq!(shown("don't «кавычки» שלום"), ["don't", "кавычки", "שלום"]);
    assert_eq!(shown("mиx a b2 NASA IMPORTANT"), ["IMPORTANT"]);
}

#[test]
fn addresses_and_long_runs_are_passed_over() {
    assert_eq!(shown("me@example.com ~/one a//b #tag example.com"), [""; 0]);
    assert_eq!(shown("and/or End.Start"), ["and", "or", "End", "Start"]);
    assert_eq!(shown(&"a".repeat(256)).len(), 1);
    assert_eq!(shown(&"a".repeat(257)).len(), 0);
}

#[test]
fn a_word_with_hyphens_keeps_its_parts() {
    let letters: Vec<u16> = "- машина-лапма".encode_utf16().collect();
    let words = words(&letters, 0..usize::MAX);
    assert_eq!((words.len(), words[0].script), (1, Script::Cyrillic));
    let parts: Vec<_> = words[0]
        .parts
        .iter()
        .map(|part| part.range.clone())
        .collect();
    assert_eq!((words[0].range.clone(), parts), (2..14, vec![2..8, 9..14]));
}
