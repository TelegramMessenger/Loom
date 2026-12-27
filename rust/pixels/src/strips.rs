use std::num::NonZero;
use std::sync::Mutex;
use std::thread::{Builder, Scope};

const AREA_PER_WORKER: usize = 1 << 18;
const MOST_WORKERS: usize = 8;

pub(crate) type Block<T, const LANES: usize> = [[T; 4]; LANES];

pub(crate) fn workers(area: usize, lines: usize) -> usize {
    let wanted = (area / AREA_PER_WORKER).min(lines).min(MOST_WORKERS);
    if wanted < 2 { 1 } else { wanted.min(std::thread::available_parallelism().map_or(1, NonZero::get)) }
}

pub(crate) fn share<T: Send>(parts: impl ExactSizeIterator<Item = T> + Send, workers: usize, work: impl Fn(T) + Sync) {
    if workers < 2 {
        return parts.for_each(work);
    }
    let helpers = parts.len().saturating_sub(1);
    let parts = Mutex::new(parts);
    let run = || {
        while let Some(part) = parts.lock().ok().and_then(|mut parts| parts.next()) {
            work(part);
        }
    };
    std::thread::scope(|scope| {
        let _ = (0..helpers).try_for_each(|_| start(scope, run));
        run();
    });
}

fn start<'scope>(scope: &'scope Scope<'scope, '_>, work: impl FnOnce() + Send + 'scope) -> std::io::Result<()> {
    #[cfg(test)]
    if !tests::granted() {
        return Err(std::io::ErrorKind::WouldBlock.into());
    }
    Builder::new().spawn_scoped(scope, work).map(drop)
}

pub(crate) struct Strip<T, const LANES: usize> {
    before: usize,
    source: Vec<Block<T, LANES>>,
    target: Vec<Block<T, LANES>>,
}

impl<T: Copy + Default, const LANES: usize> Strip<T, LANES> {
    fn new(length: usize, before: usize, after: usize) -> Self {
        let empty = [[T::default(); 4]; LANES];
        Self { before, source: vec![empty; before + length + after], target: vec![empty; length] }
    }
}

pub(crate) fn across<T: Copy + Default + Send, const LANES: usize>(
    pixels: &mut [[T; 4]],
    width: usize,
    (before, after): (usize, usize),
    work: impl Fn(&mut [Block<T, LANES>], &mut [Block<T, LANES>]) + Sync,
) {
    let height = pixels.len() / width;
    let workers = workers(pixels.len() * 2, height.div_ceil(LANES));
    let share_of_lines = height.div_ceil(LANES).div_ceil(workers) * LANES;
    share(pixels.chunks_mut(share_of_lines * width), workers, |part| {
        let mut strip = Strip::<T, LANES>::new(width, before, after);
        for lines in part.chunks_mut(LANES * width) {
            for (lane, line) in lines.chunks_exact(width).enumerate() {
                strip.source[strip.before..].iter_mut().zip(line).for_each(|(block, &pixel)| block[lane] = pixel);
            }
            work(&mut strip.source, &mut strip.target);
            for (lane, line) in lines.chunks_exact_mut(width).enumerate() {
                line.iter_mut().zip(&strip.target).for_each(|(pixel, block)| *pixel = block[lane]);
            }
        }
    });
}

pub(crate) fn down<T: Copy + Default + Send, const LANES: usize>(
    pixels: &mut [[T; 4]],
    width: usize,
    (before, after): (usize, usize),
    work: impl Fn(&mut [Block<T, LANES>], &mut [Block<T, LANES>]) + Sync,
) {
    let height = pixels.len() / width;
    let workers = workers(pixels.len() * 2, width.div_ceil(LANES));
    let share_of_columns = width.div_ceil(LANES).div_ceil(workers) * LANES;
    let mut parts: Vec<Vec<&mut [[T; 4]]>> = Vec::new();
    parts.resize_with(width.div_ceil(share_of_columns), || Vec::with_capacity(height));
    for line in pixels.chunks_exact_mut(width) {
        parts.iter_mut().zip(line.chunks_mut(share_of_columns)).for_each(|(part, piece)| part.push(piece));
    }
    share(parts.into_iter(), workers, |mut part| {
        let mut strip = Strip::<T, LANES>::new(height, before, after);
        for left in (0..part[0].len()).step_by(LANES) {
            let columns = left..(left + LANES).min(part[0].len());
            for (block, line) in strip.source[strip.before..].iter_mut().zip(&part) {
                block[..columns.len()].copy_from_slice(&line[columns.clone()]);
            }
            work(&mut strip.source, &mut strip.target);
            for (line, block) in part.iter_mut().zip(&strip.target) {
                line[columns.clone()].copy_from_slice(&block[..columns.len()]);
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;
    use std::sync::atomic::{AtomicUsize, Ordering};

    thread_local! {
        static GRANTED: Cell<usize> = const { Cell::new(usize::MAX) };
    }

    pub(super) fn granted() -> bool {
        GRANTED.with(|left| {
            let allowed = left.get() > 0;
            left.set(left.get().saturating_sub(1));
            allowed
        })
    }

    #[test]
    fn every_part_runs_once_whenever_the_system_refuses() {
        for given in [0, 1, 3, 7, usize::MAX] {
            GRANTED.with(|left| left.set(given));
            let runs: Vec<AtomicUsize> = (0..8).map(|_| AtomicUsize::new(0)).collect();
            super::share(runs.iter(), 8, |run| _ = run.fetch_add(1, Ordering::Relaxed));
            assert!(runs.iter().all(|run| run.load(Ordering::Relaxed) == 1), "{given} threads");
        }
    }
}
