use loom_strings::key_order;

#[test]
fn keys_are_written_in_the_order_of_swift() {
    let blank = ["", "\u{1}", "\u{1f}", "\u{7f}", "\t", "\n", "\r", " "];
    let marks = "_ - , ; : ! ? . ' \" ( ) [ ] { {0} } @ * / \\ & # % ` ^ + < = > | ~ $ $a";
    let numbers = "18446744073709551616 1 01 1a 1A 01a 2 02 10 18446744073709551615";
    let names = "a A a_b a-b a1 a01 A1 a2 a10 ab aB Ab AB b x1y2 x1y02 x01y2 x01y02 z";
    let shown = [marks, numbers, names].into_iter().flat_map(|keys| keys.split(' '));
    let keys: Vec<&str> = blank.into_iter().chain(shown).collect();
    for (place, key) in keys.iter().enumerate() {
        for (other, next) in keys.iter().enumerate() {
            assert_eq!(key_order(key, next), place.cmp(&other), "{key:?} {next:?}");
        }
    }
}
