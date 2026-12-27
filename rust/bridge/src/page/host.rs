use super::frame::Writer;
use loom_runtime::session::Session;
use std::{
    collections::BTreeMap,
    sync::{Mutex, PoisonError},
};

pub(crate) type Call = extern "C" fn(u64, u32, u64, usize);

pub(crate) const TEXT: u32 = 0;
pub(crate) const PICTURE: u32 = 1;
pub(crate) const FUNCTION: u32 = 2;
pub(crate) const BUILTIN: u32 = 3;
pub(crate) const REFUSAL: u32 = 4;

const INHERITED: [u16; 9] = [18, 24, 25, 26, 53, 107, 108, 172, 256];

static ANSWERS: Mutex<BTreeMap<u64, Vec<u8>>> = Mutex::new(BTreeMap::new());

#[derive(Clone, Copy)]
pub(crate) struct Asker {
    host: u64,
    call: Call,
}

impl Asker {
    pub(crate) fn new(host: u64, call: Call) -> Self {
        Self { host, call }
    }

    pub(crate) fn ask(&self, kind: u32, request: Vec<u8>) -> Option<Vec<u8>> {
        let kept = crate::bytes(|| Some(request));
        (self.call)(self.host, kind, kept.id, kept.length);
        crate::free(kept.id);
        ANSWERS
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .remove(&kept.id)
    }

    pub(crate) fn refuse(&self, reason: String) {
        self.ask(REFUSAL, reason.into_bytes());
    }
}

pub(crate) fn answer(request: u64, bytes: Option<&[u8]>) -> bool {
    let Some(bytes) = bytes.filter(|bytes| bytes.len() <= 16 << 20) else {
        return false;
    };
    if crate::find::<Vec<u8>>(request).is_none() {
        return false;
    }
    ANSWERS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .insert(request, bytes.to_vec());
    true
}

pub(crate) fn element(page: &Session<'_>, instance: u32) -> Option<Vec<u8>> {
    let mut w = Writer(Vec::new());
    let mut next = Some(instance);
    let mut depth = 0;
    while let Some(at) = next {
        depth += 1;
        if depth > 512 {
            return None;
        }
        let item = page.instances().get(at as usize)?;
        let own = at == instance;
        let props = item
            .properties
            .slice(page.properties())?
            .iter()
            .filter(|p| p.action.is_none() && (own || INHERITED.contains(&p.key)));
        let count = props.clone().count();
        next = item.parent;
        if !own && count == 0 {
            continue;
        }
        w.byte(item.kind)?;
        w.count(count)?;
        for p in props {
            w.put(&p.key.to_le_bytes())?;
            w.value(page.values(), p.value, 0)?;
        }
    }
    Some(w.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    static ASKED: AtomicUsize = AtomicUsize::new(0);
    static REFUSED: AtomicUsize = AtomicUsize::new(0);

    extern "C" fn native(host: u64, kind: u32, request: u64, length: usize) {
        let question = crate::find::<Vec<u8>>(request).unwrap();
        assert_eq!(question.len(), length);
        if kind == REFUSAL {
            REFUSED.fetch_add(1, Ordering::Relaxed);
            return;
        }
        ASKED.fetch_add(1, Ordering::Relaxed);
        let mut w = Writer(b"LPI1".to_vec());
        if kind > PICTURE || host == 2 {
            return;
        }
        w.byte(6).unwrap();
        w.count(2).unwrap();
        for side in [40., 16.] {
            w.byte(4).unwrap();
            w.floats(&[side]).unwrap();
        }
        assert!(answer(request, Some(&w.0)));
    }

    fn opening() -> Vec<u8> {
        let mut w = Writer(b"LPI1".to_vec());
        w.byte(6).unwrap();
        w.count(5).unwrap();
        w.byte(6).unwrap();
        w.count(8).unwrap();
        for side in [320., 480., 0., 1., 2.] {
            w.byte(4).unwrap();
            w.floats(&[side]).unwrap();
        }
        w.byte(3).unwrap();
        w.put(&0i64.to_le_bytes()).unwrap();
        w.byte(0).unwrap();
        w.byte(3).unwrap();
        w.put(&1i64.to_le_bytes()).unwrap();
        for tag in [6, 6, 7] {
            w.byte(tag).unwrap();
            w.count(0).unwrap();
        }
        w.byte(6).unwrap();
        w.count(7).unwrap();
        for whole in [0i64, 3] {
            w.byte(3).unwrap();
            w.put(&whole.to_le_bytes()).unwrap();
        }
        for part in [0., 50., 0., 0.] {
            w.byte(4).unwrap();
            w.floats(&[part]).unwrap();
        }
        for count in [1, 4] {
            w.byte(6).unwrap();
            w.count(count).unwrap();
        }
        for part in [0.1, 0.2, 0.3, 1.] {
            w.byte(4).unwrap();
            w.floats(&[part]).unwrap();
        }
        w.0
    }

    #[test]
    fn a_page_asks_its_host_for_sizes_and_reports_why_it_refused() {
        let document = include_bytes!("../../../../Tests/Fixtures/format/format.v6.loomb");
        let open = |host| {
            super::super::open_hosted(
                Some(document),
                2,
                Some(&opening()),
                Asker::new(host, native),
            )
        };
        let page = open(1);
        assert_eq!(page.state, crate::DONE);
        assert!(ASKED.load(Ordering::Relaxed) > 0);
        assert_eq!(REFUSED.load(Ordering::Relaxed), 0);
        assert!(super::super::motion(page.id).length >= 9);
        assert!(super::super::element(page.id, 0).length > 0);
        assert_eq!(super::super::element(page.id, u32::MAX).state, crate::REFUSED);
        assert!(crate::free(page.id));
        assert_eq!(open(2).state, crate::REFUSED);
        assert_eq!(REFUSED.load(Ordering::Relaxed), 1);
        assert!(!answer(u64::MAX, Some(b"")));
        assert!(ANSWERS.lock().unwrap().is_empty());
    }
}
