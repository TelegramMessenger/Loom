#![forbid(unsafe_code)]
use loom_runtime::binary::DecodeProfile;
use loom_runtime::document::decode;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::page::{PageLayout, TextHost, TextItem};
use loom_runtime::model::Trust;
use loom_runtime::session::{Event, Session};

const PAGE: &[u8] = include_bytes!("../../../Tests/Fixtures/format/format.v6.loomb");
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
