use super::GridPathfinder;

fn maze(size: usize, seed: u64) -> Vec<u8> {
    let mut state = seed;
    let mut next = || {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        state >> 33
    };
    let mut cells: Vec<u8> = (0..size * size)
        .map(|_| match next() % 100 {
            0..28 => 255,
            28..35 => (next() % 200) as u8,
            _ => 0,
        })
        .collect();
    cells[0] = 0;
    cells[size * size - 1] = 0;
    cells
}

fn memory(finder: &GridPathfinder) -> [usize; 3] {
    [finder.records.capacity(), finder.padded.capacity(), finder.queue.capacity()]
}

#[test]
fn a_second_search_of_the_same_size_takes_no_new_memory() {
    for size in [16, 128] {
        let cells = maze(size, 11);
        let (mut finder, mut path) = (GridPathfinder::default(), Vec::new());
        let end = size as i32 - 1;
        let mut search = |finder: &mut GridPathfinder, size: usize, end: i32| {
            let side = size as i64;
            finder.find_path(side, side, &cells[..size * size], [0; 2], [end; 2], true, true, i64::MAX, &mut path);
            path.capacity()
        };
        let path_memory = search(&mut finder, size, end);
        let known = memory(&finder);
        for _ in 0..100 {
            assert_eq!(search(&mut finder, size, end), path_memory);
            assert_eq!(memory(&finder), known);
        }
    }
}

#[test]
fn a_smaller_search_keeps_the_memory_of_a_larger_one() {
    let cells = maze(128, 11);
    let (mut finder, mut path) = (GridPathfinder::default(), Vec::new());
    finder.find_path(128, 128, &cells, [0; 2], [127; 2], true, true, i64::MAX, &mut path);
    let [records, _, queue] = memory(&finder);
    finder.find_path(16, 16, &cells[..256], [0; 2], [15; 2], true, true, i64::MAX, &mut path);
    assert_eq!([memory(&finder)[0], memory(&finder)[2]], [records, queue]);
}
