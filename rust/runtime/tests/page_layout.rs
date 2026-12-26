#![forbid(unsafe_code)]
use loom_runtime::binary::DecodeProfile;
use loom_runtime::document::decode;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::page::{PageLayout, TextHost, TextItem};
use loom_runtime::layout::tree::Kind;
use loom_runtime::model::{Trust, Value};
use loom_runtime::session::{Event, Session};
use loom_runtime::values::Values;

const PAGE: &[u8] = include_bytes!("../../../Tests/Fixtures/format/format.v6.loomb");
const STRIP: &str = "4c4f4f4d040003000178047365656e0002010300020300000201020103010100030206000101000101041100020a00038c010b000328001000022700060903000302030403060308030a030c030e031028010001000100010100030001011e0004e40003000a000390030b00032824030001020300000700";
const CHAT: &str = "4c4f4f4d040006000167056669727374016e06626f74746f6d076561726c696572000301000203000303900300040301010102090f02010200090200000306060400030006050808000378070900032803010100033c06010101000103041100010b01020010000227010028010101000d00010100030001010c000255000504e500030001020301050000000700";
const TAP: u16 = 35;

#[derive(Default)]
struct Cells {
    asked: usize,
}

impl TextHost for Cells {
    fn text(&mut self, item: TextItem<'_>, max_width: f64) -> TextAnswer {
        self.asked += 1;
        let columns = ((max_width.clamp(0.0, 8e6) / 8.0) as usize).max(1);
        let count = item.text.encode_utf16().count();
        TextAnswer {
            size: Size {
                width: columns.min(count) as f64 * 8.0,
                height: count.div_ceil(columns).max(1) as f64 * 16.0,
            },
            reusable: true,
        }
    }

    fn image(&mut self, _: &str) -> Size {
        Size { width: 16.0, height: 16.0 }
    }
}

fn frames(page: &PageLayout, session: &Session<'_>) -> Vec<[u64; 4]> {
    (0..session.instances().len())
        .map(|i| {
            let f = page.layout.n(page.element(i).unwrap()).frame;
            [f.x, f.y, f.width, f.height].map(f64::to_bits)
        })
        .collect()
}

fn fresh(session: &Session<'_>, viewport: Size) -> Vec<[u64; 4]> {
    let mut page = PageLayout::default();
    page.layout.scale = 1.0;
    page.layout(session, &mut Cells::default(), viewport).unwrap();
    frames(&page, session)
}

fn bytes(hex: &str) -> Vec<u8> {
    let digits = (0..hex.len()).step_by(2);
    digits.map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

fn scroll_of(page: &PageLayout, session: &Session<'_>) -> u32 {
    let elements = (0..session.instances().len()).map(|i| page.element(i).unwrap());
    let mut scrolls =
        elements.filter(|&e| matches!(page.layout.n(e).kind, Kind::Scroll | Kind::HScroll));
    scrolls.next().unwrap()
}

fn tap(session: &mut Session<'_>) {
    let instance = session
        .instances()
        .iter()
        .position(|i| {
            let props = i.properties.slice(session.properties()).unwrap();
            props.iter().any(|p| p.key == TAP && p.action.is_some())
        })
        .unwrap() as u32;
    session.step(&[Event::Activate { instance, property: TAP }]).unwrap();
}

#[test]
fn a_page_updated_in_place_has_the_frames_of_a_fresh_page() {
    let document = decode(PAGE, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    page.layout.scale = 1.0;
    let mut host = Cells::default();
    let mut seen = Vec::new();
    for (step, width) in [400.0, 400.0, 90.0, 40.0, 400.0].into_iter().enumerate() {
        let viewport = Size { width, height: 700.0 };
        page.layout(&session, &mut host, viewport).unwrap();
        assert_eq!(frames(&page, &session), fresh(&session, viewport), "step {step}");
        seen.push(frames(&page, &session));
        tap(&mut session);
    }
    assert_ne!(seen[0], seen[1], "the tap changes the layout");
}

#[test]
fn an_idle_frame_measures_and_places_nothing() {
    let document = decode(PAGE, DecodeProfile::Bundled).unwrap();
    let session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    let mut host = Cells::default();
    let viewport = Size { width: 400.0, height: 700.0 };
    page.layout(&session, &mut host, viewport).unwrap();
    let asked = host.asked;
    let work = (page.layout.measure_count, page.layout.arrange_count);
    assert!(asked > 0);
    page.layout(&session, &mut host, viewport).unwrap();
    assert_eq!(host.asked, asked);
    assert_eq!((page.layout.measure_count, page.layout.arrange_count), work);
}

#[test]
fn a_strip_from_right_to_left_tells_the_page_how_far_it_is_from_the_right() {
    let data = bytes(STRIP);
    let document = decode(&data, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    page.layout.right_to_left = true;
    let mut host = Cells::default();
    let viewport = Size { width: 300.0, height: 400.0 };
    page.show(&mut session, &mut host, viewport).unwrap();
    let strip = scroll_of(&page, &session);
    assert_eq!(page.layout.offset(strip).x, 330.0);
    assert_eq!(session.state()[..2], [Value::Int(0), Value::Int(0)]);
    page.scroll_by(strip, -100.0);
    page.show(&mut session, &mut host, viewport).unwrap();
    assert_eq!(page.layout.offset(strip).x, 230.0);
    assert_eq!(session.state()[..2], [Value::Int(100), Value::Int(1)]);
}

fn field(values: Values<'_>, record: Value, name: &str) -> i64 {
    let Value::Record(id) = record else { panic!("no geometry") };
    let (keys, fields) = values.record(id).unwrap();
    let at = keys.iter().position(|&k| values.string(k).unwrap() == name).unwrap();
    values.integer(fields[at]).unwrap()
}

#[test]
fn shown_rows_keep_their_place_when_rows_are_added_above_and_far_rows_are_measured() {
    let data = bytes(CHAT);
    let document = decode(&data, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    page.layout.scale = 2.0;
    page.row_keep = Some(4.0);
    let mut host = Cells::default();
    let viewport = Size { width: 300.0, height: 400.0 };
    let mut seen = Vec::new();
    for step in 0..4 {
        match step {
            1 | 3 => {
                let list = scroll_of(&page, &session);
                page.scroll_by(list, if step == 1 { -1500.0 } else { -1000.0 });
            }
            2 => session.step(&[Event::Handler("earlier", &[])]).unwrap(),
            _ => {}
        }
        for _ in 0..2 {
            page.show(&mut session, &mut host, viewport).unwrap();
        }
        let geometry = session.state()[0];
        seen.push(["contentHeight", "fromBottom", "y"].map(|f| field(session.values(), geometry, f)));
    }
    assert_eq!(
        seen,
        [[11520, 0, 11120], [10840, 940, 9500], [12640, 940, 11300], [12120, 1580, 10140]]
    );
}

#[test]
fn calm_scroll_without_new_rows_skips_relayout_and_still_fetches_across_window_edges() {
    let data = bytes(CHAT);
    let document = decode(&data, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    page.layout.scale = 2.0;
    page.row_keep = Some(4.0);
    let mut host = Cells::default();
    let viewport = Size { width: 300.0, height: 400.0 };
    page.show(&mut session, &mut host, viewport).unwrap();
    let list = scroll_of(&page, &session);
    assert!(page.scroll_by(list, -100.0));
    page.show(&mut session, &mut host, viewport).unwrap();
    assert!(page.scroll_by(list, 60.0));
    page.show(&mut session, &mut host, viewport).unwrap();
    let counts = (page.layout.measure_count, page.layout.arrange_count, page.layout.move_count);
    let start_y = page.layout.offset(list).y;
    for delta in [-10.0, 10.0, -10.0, 10.0] {
        assert!(page.scroll_by(list, delta));
        page.show(&mut session, &mut host, viewport).unwrap();
        assert_eq!(
            field(session.values(), session.state()[0], "y") as f64,
            page.layout.offset(list).y
        );
    }
    assert_eq!(page.layout.offset(list).y, start_y);
    assert_eq!(
        (page.layout.measure_count, page.layout.arrange_count, page.layout.move_count),
        counts
    );
    assert!(page.scroll_by(list, -1500.0));
    page.show(&mut session, &mut host, viewport).unwrap();
    assert!(page.layout.measure_count > counts.0);
    assert!(page.layout.offset(list).y < start_y);
}
