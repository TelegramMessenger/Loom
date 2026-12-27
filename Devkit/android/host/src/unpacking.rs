use std::{
    io::{self, Cursor},
    path::Path,
    sync::atomic::{AtomicUsize, Ordering},
    thread,
};
use tar::{Archive, Entry};

const WORKERS: usize = 4;

pub fn unpack(archive: &[u8], folder: &Path) -> io::Result<()> {
    let next = AtomicUsize::new(0);
    let take = || next.fetch_add(1, Ordering::Relaxed);
    let work = || {
        let mut mine = take();
        for (number, entry) in Archive::new(Cursor::new(archive)).entries_with_seek()?.enumerate() {
            let mut entry = entry?;
            if number == mine {
                if !is_link(&entry) {
                    entry.unpack_in(folder)?;
                }
                mine = take();
            }
        }
        Ok(())
    };
    let workers = thread::available_parallelism().map_or(1, |cores| cores.get().min(WORKERS));
    thread::scope(|scope| {
        let others: Vec<_> = (1..workers).map(|_| scope.spawn(work)).collect();
        others.into_iter().map(|other| other.join().unwrap_or_else(|_| Err(io::Error::other("a worker stopped")))).fold(work(), io::Result::and)
    })?;
    for entry in Archive::new(Cursor::new(archive)).entries_with_seek()? {
        let mut entry = entry?;
        if is_link(&entry) {
            entry.unpack_in(folder)?;
        }
    }
    Ok(())
}

fn is_link(entry: &Entry<'_, Cursor<&[u8]>>) -> bool {
    entry.header().entry_type().is_hard_link()
}
