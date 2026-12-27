use super::{Grid, GridPathfinder};
use crate::Cell;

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

fn searched(size: usize, cells: &[u8], [from, to]: [Cell; 2], diagonal: bool, limit: i64) -> (bool, i64, Vec<Cell>) {
    let (mut finder, mut path) = (GridPathfinder::default(), Vec::new());
    let grid = Grid::new(size as i64, size as i64, cells).unwrap();
    let is_found = finder.trace::<false>(grid, from, to, diagonal, limit, &mut path);
    path.reverse();
    (is_found, finder.last_expanded, path)
}

#[test]
fn near_and_far_targets_have_the_answers_of_a_new_search() {
    let (mut finder, mut path) = (GridPathfinder::default(), Vec::new());
    let mut neighbours = 0;
    for seed in 1..=600 {
        let size = [3, 7, 20, 62][seed % 4];
        let cells = maze(size, seed as u64);
        let place = |number: usize| [(number * 31 % size) as i32, (number * 17 % size) as i32];
        let is_open = |[x, y]: Cell| cells.get(y as usize * size + x as usize).is_some_and(|cell| *cell != 255);
        for number in 0..40 {
            let from = place(number + seed);
            let reach = [2, 3, size][number % 3];
            let to = [0, 1].map(|axis| {
                (from[axis] + (number * (axis + 5) % (2 * reach - 1)) as i32 + 1 - reach as i32)
                    .clamp(0, size as i32 - 1)
            });
            if from == to || !is_open(from) || !is_open(to) {
                continue;
            }
            neighbours += usize::from(from[0].abs_diff(to[0]).max(from[1].abs_diff(to[1])) == 1);
            for (diagonal, limit) in [(true, i64::MAX), (false, i64::MAX), (true, 0), (true, 1), (true, 2), (false, 3)]
            {
                let side = size as i64;
                let is_found = finder.find_path(side, side, &cells, from, to, diagonal, false, limit, &mut path);
                let expected = searched(size, &cells, [from, to], diagonal, limit);
                assert_eq!(
                    (is_found, finder.last_expanded(), path.clone()),
                    expected,
                    "{seed} {from:?} {to:?} {diagonal} {limit}"
                );
            }
        }
    }
    assert!(neighbours > 1000, "{neighbours}");
}
