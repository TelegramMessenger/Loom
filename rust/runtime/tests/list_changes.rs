#![forbid(unsafe_code)]
use loom_runtime::binary::DecodeProfile;
use loom_runtime::document::decode;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::page::{PageLayout, TextHost, TextItem};
use loom_runtime::layout::tree::NIL;
use loom_runtime::model::{SlotId, Trust, Value};
use loom_runtime::session::{Event, Input, Session};

const SWIFT: &str = include_str!("fixtures/list-changes.txt");
const VIEWPORT: Size = Size {
    width: 300.0,
    height: 400.0,
};

struct Cells;

impl TextHost for Cells {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        let width = item.text.len() as f64 * 8.0;
        TextAnswer {
            size: Size { width, height: 16.0 },
            reusable: true,
        }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

fn bytes(hex: &str) -> Vec<u8> {
    let digits = (0..hex.len()).step_by(2);
    digits.map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

fn set(session: &mut Session<'_>, ids: &str) {
    let ids = ids.split(' ').map(|id| id.parse::<i64>().unwrap());
    let rows: Vec<_> = ids
        .map(|id| [("h", Input::Int(24 + id * 7 % 30)), ("id", Input::Int(id))])
        .collect();
    let rows: Vec<_> = rows.iter().map(|row| Input::Record(row)).collect();
    session.step(&[Event::Set(SlotId(0), Input::List(&rows))]).unwrap();
}

fn seen(page: &PageLayout, session: &Session<'_>) -> String {
    let tree = &page.layout.tree;
    let instances = session.instances();
    let mut out = Vec::new();
    for (at, instance) in instances.iter().enumerate() {
        if instance.row_index.is_none() {
            continue;
        }
        let mut leaf = page.element(at).unwrap();
        while tree.n(leaf).kind.transparent() {
            leaf = tree.children(leaf)[0];
        }
        let (mut top, mut e) = (-tree.offset(page.root()).y, leaf);
        while e != NIL {
            top += tree.n(e).frame.y;
            e = tree.n(e).parent;
        }
        if top + tree.n(leaf).frame.height <= 0.0 || top >= VIEWPORT.height {
            continue;
        }
        let text = instances[at..].iter().find_map(|i| {
            let props = i.properties.slice(session.properties()).unwrap();
            let text = props.iter().find(|p| p.key == 0 && matches!(p.value, Value::String(_)))?;
            session.values().text(text.value).ok()
        });
        out.push(format!("{}@{top}", text.unwrap()));
    }
    out.join(" ")
}

#[test]
fn rows_of_a_list_that_changes_in_two_places_stand_where_they_stand_in_swift() {
    let mut wrong = Vec::new();
    let mut steps = 0;
    for part in SWIFT.split("page ").skip(1) {
        let mut lines = part.lines();
        let (name, code) = lines.next().unwrap().split_once(": ").unwrap();
        let data = bytes(code);
        let document = decode(&data, DecodeProfile::Bundled).unwrap();
        let mut session = Session::open(document, Trust::App).unwrap();
        let mut page = PageLayout::default();
        page.layout.scale = 2.0;
        page.row_keep = Some(4.0);
        for line in lines {
            let (step, want) = line.split_once(" = ").unwrap();
            let (change, ids) = step.split_once(": ").unwrap();
            set(&mut session, ids);
            if change.ends_with("scroll up") {
                page.scroll_by(page.root(), -160.0);
            }
            page.show(&mut session, &mut Cells, VIEWPORT).unwrap();
            let seen = seen(&page, &session);
            steps += 1;
            if seen != want {
                wrong.push(format!("{name}, {change}\n swift {want}\n rust  {seen}"));
            }
        }
    }
    assert!(wrong.is_empty(), "{} differ\n{}", wrong.len(), wrong.join("\n"));
    assert_eq!(steps, 51);
}
