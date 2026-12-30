use super::{ask, commands, host, int, list, motion_tests, num, open_hosted, text};
use crate::page::{PageHandle, with_page_snapshot};
use loom_runtime::layout::tree::Kind;

macro_rules! fixture {
    ($id:literal) => { include_str!(concat!("../../../../../Tests/Fixtures/row-pin-", $id, ".loom")) };
}

fn surface(now: f64, scale: f64, flags: usize) -> Vec<u8> {
    list(&[int(200), int(300), num(now), num(scale), int(1), int(flags), vec![0], int(0)])
}

fn page(source: &str, draws: bool) -> u64 {
    extern "C" fn noop(_: u64, _: u32, _: u64, _: usize) {}
    let mode = if draws { "drawsPins" } else { "rawInputs" };
    let config = commands(&[list(&[]), vec![7, 0, 0, 0, 0], vec![0], vec![2], text(mode)]);
    let doc = motion_tests::test_document(source);
    let page = open_hosted(Some(&doc), 2, Some(&config), host::Asker::new(0, noop));
    assert_eq!(page.state, crate::DONE);
    ask(page.id, &[text("render"), surface(1., 1., 0), list(&[])]).unwrap();
    page.id
}

struct Pair {
    source: u64,
    overlay: u64,
    scroll: usize,
    offset: f64,
    now: f64,
    scale: f64,
    flags: usize,
    native: bool,
}

impl Drop for Pair {
    fn drop(&mut self) {
        crate::free(self.source);
        crate::free(self.overlay);
    }
}

impl Pair {
    fn new(overlay: &str, native: bool) -> Self {
        let source = page(&fixture!("source-list").replace("__rows__", "400"), false);
        let scroll = with_page_snapshot(source, |s| s.session.instances().iter().position(|i| i.kind == Kind::Scroll as u8).unwrap()).unwrap();
        Self { source, overlay: page(overlay, !native), scroll, offset: 0., now: 1., scale: 1., flags: 0, native }
    }

    fn follow(&self, holding: bool, duration: f64) -> Vec<u8> {
        let release = if duration > 0. { list(&[num(duration), int(0), int(0), int(1), int(1)]) } else { vec![0] };
        let native = if self.native { list(&[num(self.offset), vec![1], vec![1], list(&[]), list(&[])]) } else { vec![0] };
        let pins = list(&[int(self.source as usize), vec![if holding { 2 } else { 1 }], release, native]);
        ask(self.overlay, &[text("render"), surface(self.now, self.scale, self.flags), list(&[]), pins]).unwrap()
    }

    fn scroll(&mut self, offset: f64) {
        self.now += 0.01;
        let moves = list(&[list(&[int(self.scroll), num(offset - self.offset)])]);
        ask(self.source, &[text("render"), surface(self.now, self.scale, 0), moves]).unwrap();
        self.offset = offset;
    }

    fn at(&mut self, offset: f64) -> Vec<u8> {
        self.scroll(offset);
        self.follow(false, 0.)
    }

    fn y(&self, name: &str) -> f64 {
        motion_tests::rect(self.overlay, name).y
    }

    fn log(&self) -> Vec<u8> {
        ask(self.overlay, &[text("read"), int(0)]).unwrap()
    }

    fn count(&self) -> usize {
        let handle = crate::find::<PageHandle>(self.overlay).unwrap();
        let guard = handle.lock().unwrap();
        guard.as_ref().unwrap().page.pin_scroll().unwrap().local.len()
    }
}

#[test]
fn scrolls_source_and_reports_only_changed_layers() {
    for native in [false, true] {
        let mut pair = Pair::new(fixture!("bottom-level"), native);
        let first = pair.at(0.);
        assert_eq!([pair.y("photo"), pair.y("topic")], [254., 50.]);
        assert_eq!(first[28], 1);
        assert_eq!(&first[29..33], &3_u32.to_le_bytes());
        pair.at(400.);
        assert_eq!([pair.y("photo"), pair.y("date"), pair.y("topic")], [207., 0., 30.]);
        let slid = pair.at(401.);
        assert_eq!(pair.y("photo"), 206.);
        assert_eq!(&slid[20..28], &401_f64.to_le_bytes());
        assert_eq!(&slid[28..], &[0; 5]);
        pair.source = { crate::free(pair.source); 0 };
        pair.follow(false, 0.);
        assert_eq!(pair.y("photo"), 0.);
        assert_eq!(pair.count(), 0);
    }
}

#[test]
fn held_removed_before_new_leader_and_before_removed_identifiers_are_reused() {
    let mut pair = Pair::new(fixture!("fast-scroll"), false);
    for y in [0., 6., 14., 505.] { pair.at(y); }
    assert_eq!(pair.log(), list(&["d0 true false", "d0 true true", "d0 false false", "d1 true false"].map(text)));
    ask(pair.overlay, &[text("send"), int(2), list(&[int(0), int(1), list(&[int(0)])])]).unwrap();
    pair.now = 2.;
    pair.follow(false, 0.);
    assert_eq!(pair.count(), 1);
    assert!(pair.log().ends_with(&text("d1 false false")));
}

#[test]
fn follows_the_window_and_recycles_only_its_keys() {
    let mut pair = Pair::new(fixture!("window"), false);
    for offset in [0., 10_000., 0., 10_000.] {
        let reply = pair.at(offset);
        assert!((2..=7).contains(&pair.count()));
        assert_eq!(&reply[16..20], &0_u32.to_le_bytes());
        if offset > 0. {
            assert_eq!([pair.y("p50"), pair.y("p51")], [170., 270.]);
        }
    }
}

#[test]
fn switches_leaders_holds_and_releases_at_the_actual_positions() {
    for native in [true, false] {
        let mut pair = Pair::new(fixture!("leader-switch"), native);
        pair.at(440.);
        assert_eq!(pair.y("topic"), 28.);
        let hop = pair.at(460.);
        if native {
            assert_eq!(pair.y("topic"), 60.);
            assert!(hop.windows(8).any(|w| w == (-32_f64).to_le_bytes()));
        } else {
            assert_eq!(pair.y("topic"), 28.);
            pair.now += 0.36;
            pair.follow(false, 0.);
            assert_eq!(pair.y("topic"), 60.);
        }
        pair.flags = 4;
        pair.at(440.);
        assert_eq!(pair.y("topic"), 28.);
        pair.flags = 0;
        pair.follow(true, 0.);
        pair.scroll(460.);
        pair.follow(true, 0.);
        assert_eq!(pair.y("topic"), 28.);
        let release = pair.follow(false, 0.2);
        if native {
            assert!(release.windows(8).any(|w| w == (-32_f64).to_le_bytes()));
        } else {
            assert_eq!(pair.y("topic"), 28.);
            pair.now += 0.1;
            pair.follow(false, 0.);
            assert!((pair.y("topic") - 44.).abs() < 0.01);
        }
        pair.now += 0.21;
        pair.follow(false, 0.);
        assert_eq!(pair.y("topic"), 60.);
    }
}

#[test]
fn scroll_notice_starts_and_rests_once() {
    let mut pair = Pair::new(fixture!("motion-notices"), false);
    for y in [0., 10., 20., 30., 40.] { pair.at(y); }
    assert_eq!(pair.log(), list(&[vec![2]]));
    for _ in 0..2 {
        pair.now += 0.25;
        pair.follow(false, 0.);
        assert_eq!(pair.log(), list(&[vec![2], vec![1]]));
    }
}

#[test]
fn parked_and_hidden_pins_do_not_reuse_the_last_shift() {
    let mut pair = Pair::new(r#"
        state from = 1
        state hide = false
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 100, height: 10).rowPin(from: from, until: nil, line: 0.3).id("pin").hidden(hide)
        }.fillWidth().fillHeight().clip()
    "#, false);
    for (scale, expected) in [(1., 0.), (2., 0.5), (1.5, 0.)] {
        pair.scale = scale;
        pair.at(125.);
        assert_eq!(pair.y("pin"), expected);
    }
    for (slot, value, count) in [(0, int(1000), 1), (1, vec![2], 0), (1, vec![1], 1), (0, int(3), 1)] {
        pair.now += 1.;
        ask(pair.overlay, &[text("send"), num(pair.now), list(&[int(0), int(slot), value])]).unwrap();
        pair.follow(false, 0.);
        assert_eq!(pair.count(), count);
        if count == 1 {
            assert_eq!(pair.y("pin"), if pair.now < 5. { -100_000. } else { 150. - 188. / 1.5 });
        }
    }
}
