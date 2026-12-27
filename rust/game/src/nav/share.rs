use std::sync::Mutex;
use std::thread::{Builder, Scope};

pub(super) fn share<T: Send>(parts: &mut [T], work: impl Fn(&mut T) + Sync) {
    let helpers = parts.len().saturating_sub(1);
    let parts = Mutex::new(parts.iter_mut());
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

#[cfg(test)]
mod tests {
    use std::cell::Cell;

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
    fn every_part_is_worked_once_whenever_the_system_refuses() {
        for given in [0, 1, 3, usize::MAX] {
            GRANTED.with(|left| left.set(given));
            let mut parts = [0; 4];
            super::share(&mut parts, |part| *part += 1);
            assert_eq!(parts, [1; 4], "{given} threads");
        }
    }
}
