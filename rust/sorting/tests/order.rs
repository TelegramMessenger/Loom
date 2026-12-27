use loom_sorting::sort;

fn sorted(keys: &[i32], precedes: impl Fn(i32, i32) -> bool) -> Vec<usize> {
    let mut places: Vec<usize> = (0..keys.len()).collect();
    sort(&mut places, |a, b| precedes(keys[a], keys[b]));
    places
}

#[test]
fn a_consistent_order_gives_the_stable_sort() {
    let mut seed = 1u32;
    for count in (0..200).chain([255, 256, 257, 1000, 4097]) {
        for kinds in [2, 10, 100_000] {
            let mut next = |_| {
                seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                (seed >> 8) as i32 % kinds
            };
            let mut keys: Vec<i32> = (0..count).map(&mut next).collect();
            for half in [0, count / 2, count] {
                keys[..half].sort_by(|a, b| b.cmp(a));
                let mut expected: Vec<usize> = (0..count).collect();
                expected.sort_by_key(|&place| keys[place]);
                assert_eq!(sorted(&keys, |a, b| a < b), expected);
            }
        }
    }
}

#[test]
fn keys_that_compare_with_nothing_stay_between_their_neighbors() {
    let precedes = |a: i32, b: i32| a >= 0 && b >= 0 && a < b;
    assert_eq!(sorted(&[3, 1, -1, 2, 0], precedes), [1, 0, 2, 4, 3]);
}
