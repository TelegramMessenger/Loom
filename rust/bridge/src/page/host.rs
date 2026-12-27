use super::frame::Writer;
use loom_runtime::{layout::tree::Kind, page::Snapshot, session::Session};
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
pub(crate) const MEDIA: u32 = 5;
pub(crate) const CONTROL: u32 = 6;

const SHOWN_LETTERS: u32 = 1 << 31;
const COPY_SHIFT: u32 = 24;
const TEXT_KEY: u16 = 0;
const INK_KEY: u16 = 18;
const KEYFRAMES_KEY: u16 = 72;
const OWN_TEXT: [u16; 5] = [TEXT_KEY, 37, 67, 125, 244];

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
    let mut bytes = Vec::with_capacity(512);
    element_into(page, instance, &mut bytes)?;
    Some(bytes)
}

pub(crate) fn lettered(instance: u32, copy: u8) -> Option<u32> {
    (instance < 1 << COPY_SHIFT && copy < 64).then_some(SHOWN_LETTERS | u32::from(copy) << COPY_SHIFT | instance)
}

pub(crate) fn shown_element(page: &Snapshot<'_, '_>, instance: u32) -> Option<Vec<u8>> {
    if instance & SHOWN_LETTERS == 0 {
        return element(page.session, instance);
    }
    let copy = (instance & !SHOWN_LETTERS) >> COPY_SHIFT;
    let instance = instance & ((1 << COPY_SHIFT) - 1);
    let letters = page.layout.letters(page.layout.element(instance as usize)?)?;
    let color = if copy == 0 { None } else { Some(&*letters.color.as_ref()?.0) };
    let mut bytes = Vec::with_capacity(512);
    rows_into(page.session, instance, Some((&letters.text, color)), &mut bytes)?;
    Some(bytes)
}

pub(crate) fn element_into(page: &Session<'_>, instance: u32, bytes: &mut Vec<u8>) -> Option<()> {
    rows_into(page, instance, None, bytes)
}

fn rows_into(page: &Session<'_>, instance: u32, letters: Option<(&str, Option<&str>)>, bytes: &mut Vec<u8>) -> Option<()> {
    let replaced = |key: u16| {
        letters.is_some_and(|(_, color)| OWN_TEXT.contains(&key) || key == INK_KEY && color.is_some())
    };
    let shown = letters.map_or([None, None], |(text, color)| [Some((TEXT_KEY, text)), color.map(|color| (INK_KEY, color))]);
    bytes.clear();
    let mut w = Writer(std::mem::take(bytes));
    let mut next = Some(instance);
    let mut depth = 0;
    while let Some(at) = next {
        depth += 1;
        if depth > 512 {
            return None;
        }
        let item = page.instances().get(at as usize)?;
        let own = at == instance;
        let is_drawn_still = matches!(Kind::from_code(item.kind), Some(Kind::Text | Kind::Image));
        let props = item
            .properties
            .slice(page.properties())?
            .iter()
            .filter(|p| {
                p.action.is_none()
                    && if own { !replaced(p.key) && !(is_drawn_still && p.key == KEYFRAMES_KEY) } else { INHERITED.contains(&p.key) }
            });
        let shown = shown.into_iter().flatten().filter(|_| own);
        let count = props.clone().count() + shown.clone().count();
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
        for (key, text) in shown {
            w.put(&key.to_le_bytes())?;
            w.byte(5)?;
            w.string(text)?;
        }
    }
    *bytes = w.0;
    Some(())
}

pub(crate) fn named(name: &str) -> Option<Vec<u8>> {
    let mut w = Writer(Vec::with_capacity(name.len() + 4));
    w.string(name)?;
    Some(w.0)
}

pub(crate) fn title(title: &str, size: f32) -> Option<Vec<u8>> {
    let mut w = Writer(Vec::with_capacity(64));
    w.byte(3)?;
    w.count(3)?;
    for (key, text) in [(0u16, title), (26, "medium")] {
        w.put(&key.to_le_bytes())?;
        w.byte(5)?;
        w.string(text)?;
    }
    w.put(&25u16.to_le_bytes())?;
    w.byte(4)?;
    w.floats(&[size.into()])?;
    Some(w.0)
}

#[cfg(test)]
pub(crate) mod tests {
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
        if kind == FUNCTION && host == 3 {
            assert_eq!(**question, [&10u32.to_le_bytes(), b"time.media".as_slice(), &[0; 4]].concat());
            w.byte(4).unwrap();
            w.floats(&[1.75]).unwrap();
            assert!(answer(request, Some(&w.0)));
            return;
        }
        if !matches!(kind, TEXT | PICTURE | CONTROL) || host == 2 {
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

    pub(crate) fn hosted(hex: &str, host: u64) -> u64 {
        let document: Vec<_> = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
        let page = super::super::open_hosted(Some(&document), 2, Some(&opening()), Asker::new(host, native));
        assert_eq!(page.state, crate::DONE);
        page.id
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

    #[test]
    fn the_width_of_segments_comes_from_the_width_of_their_titles() {
        let hex = "4c4f4f4d040004000141014201430000000000021a0003410006030501050205031e000300e000020000000001000100000700";
        let document: Vec<_> = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
        let page = super::super::open_hosted(Some(&document), 2, Some(&opening()), Asker::new(1, native));
        assert_eq!(page.state, crate::DONE);
        let width = crate::with_page_snapshot(page.id, |s| {
            let at = s.session.instances().iter().position(|i| i.kind == 0x1a).unwrap();
            s.layout.layout.tree.n(s.layout.element(at).unwrap()).frame.width
        });
        assert_eq!(width, Some(3. * (40. + 16.) + 8.));
        assert!(crate::free(page.id));
    }

    #[test]
    fn a_field_of_the_app_is_as_tall_as_the_app_says() {
        let hex = "4c4f4f4d04000500046e616d6501610448696e7405776869746500010105020000000209000321000503250200110005040000000001000100000700";
        let document: Vec<_> = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
        for (host, height) in [(1, 16.), (2, 28.)] {
            let page = super::super::open_hosted(Some(&document), 2, Some(&opening()), Asker::new(host, native));
            let shown = crate::with_page_snapshot(page.id, |s| {
                let at = s.session.instances().iter().position(|i| i.kind == 9).unwrap();
                s.layout.layout.tree.n(s.layout.element(at).unwrap()).frame.height
            });
            assert_eq!(shown, Some(height));
            assert!(crate::free(page.id));
        }
    }
    #[test]
    fn keyframes_with_a_start_follow_the_media_clock_of_the_app() {
        let reads_clock = "4c4f4f4d060009000573696e63650a74696d652e6d65646961086475726174696f6e047465787401410142056c6174657206617070656172010303010400010103000102020301000003000609010d0000010100000105030004000005000a0003500b000328480008000302030206020505050600030001000005070013000001010f00012601000102000000020003040108000000070000";
        let has_start = "4c4f4f4d060007000141086475726174696f6e0573696e636504746578740574696d65730142010402030405000000000002030003000005011900032848000800030204000000000000f43f0602050105060602030004000000000000e03f000200000100010000070000";
        for (hex, host, shown) in [(reads_clock, 3, "B"), (reads_clock, 1, "A"), (has_start, 3, "B"), (has_start, 1, "A")] {
            let page = hosted(hex, host);
            let text = crate::with_page_snapshot(page, |s| {
                let at = s.session.instances().iter().position(|i| i.kind == Kind::Text as u8).unwrap();
                s.layout.letters(s.layout.element(at).unwrap()).unwrap().text.to_string()
            });
            assert_eq!(text.as_deref(), Some(shown));
            assert!(crate::free(page));
        }
    }
}
