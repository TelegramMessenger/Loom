#![forbid(unsafe_code)]

use crate::{DONE, FAILED, LoomBridgeAnswer, REFUSED, find, keep};
use loom_game::{Cell, GridPathfinder};
use std::sync::Mutex;

#[repr(C)]
pub struct LoomGridQuestion {
    width: i64,
    height: i64,
    max_expanded: i64,
    from_x: i32,
    from_y: i32,
    to_x: i32,
    to_y: i32,
    diagonal: bool,
    smooth: bool,
}

impl LoomGridQuestion {
    fn ends(&self) -> [Cell; 2] {
        [[self.from_x, self.from_y], [self.to_x, self.to_y]]
    }
}

#[repr(C)]
pub struct LoomGridPath {
    expanded: i64,
    count: usize,
    state: u32,
}

impl Default for LoomGridPath {
    fn default() -> Self {
        Self {
            expanded: 0,
            count: 0,
            state: FAILED,
        }
    }
}

#[derive(Default)]
struct Finder {
    finder: GridPathfinder,
    path: Vec<Cell>,
}

fn with<R>(id: u64, work: impl FnOnce(&mut Finder) -> R) -> Option<R> {
    let finder = find::<Mutex<Finder>>(id)?;
    let mut finder = finder.lock().ok()?;
    Some(work(&mut finder))
}

pub(crate) fn new() -> LoomBridgeAnswer {
    keep(|_| 0, || Some(Mutex::new(Finder::default())))
}

pub(crate) fn find_path(
    id: u64,
    blocked: &[u8],
    question: &LoomGridQuestion,
    cells: &mut [i32],
) -> LoomGridPath {
    let [from, to] = question.ends();
    let answer = with(id, |Finder { finder, path }| {
        let is_found = finder.find_path(
            question.width,
            question.height,
            blocked,
            from,
            to,
            question.diagonal,
            question.smooth,
            question.max_expanded,
            path,
        );
        let found = path.as_flattened();
        if let Some(cells) = cells.get_mut(..found.len()) {
            cells.copy_from_slice(found);
        }
        LoomGridPath {
            expanded: finder.last_expanded(),
            count: path.len(),
            state: if is_found { DONE } else { REFUSED },
        }
    });
    answer.unwrap_or_default()
}

pub(crate) fn cells(id: u64, cells: &mut [i32]) -> bool {
    let is_whole = with(id, |finder| {
        let path = finder.path.as_flattened();
        let is_whole = path.len() == cells.len();
        if is_whole {
            cells.copy_from_slice(path);
        }
        is_whole
    });
    is_whole.unwrap_or(false)
}

pub(crate) fn line_is_clear(blocked: Option<&[u8]>, question: &LoomGridQuestion) -> bool {
    let [from, to] = question.ends();
    blocked.is_some_and(|blocked| {
        loom_game::line_is_clear(question.width, question.height, blocked, from, to)
    })
}
