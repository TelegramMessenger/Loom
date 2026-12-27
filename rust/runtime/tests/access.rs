#![forbid(unsafe_code)]
use loom_runtime::access::{AccessHost, Role, Unattended};
use loom_runtime::binary::DecodeProfile;
use loom_runtime::document::decode;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::page::{PageLayout, TextHost, TextItem};
use loom_runtime::model::Trust;
use loom_runtime::session::Session;

const PAGE: &[u8] = include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb");

struct Lines;

impl TextHost for Lines {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer {
            size: Size {
                width: item.text.len() as f64 * 8.0,
                height: 16.0,
            },
            reusable: true,
        }
    }

    fn image(&mut self, _: &str) -> Size {
        Size { width: 16.0, height: 16.0 }
    }
}

struct Menus;

impl AccessHost for Menus {
    fn offers_text_actions(&self, _: u32) -> bool {
        true
    }
}

#[test]
fn a_page_is_read_in_order_and_a_button_speaks_its_content() {
    let document = decode(PAGE, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    let viewport = Size { width: 400.0, height: 700.0 };
    page.show(&mut session, &mut Lines, viewport).unwrap();
    let nodes = page.access(&session, &Unattended).unwrap();
    assert!(nodes.iter().any(|node| node.role == Role::StaticText));
    assert!(nodes.iter().any(|node| node.role == Role::Button && !node.label.is_empty()));
    for (at, node) in nodes.iter().enumerate() {
        assert!(node.parent.is_none_or(|parent| (parent as usize) < at));
        assert!(node.enabled);
    }
    let menus = page.access(&session, &Menus).unwrap();
    assert!(menus.iter().any(|node| node.role == Role::Group));
    assert_eq!(menus.len(), nodes.len());
}

#[test]
fn the_focused_or_spoken_element_marks_one_node() {
    let document = decode(PAGE, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    page.show(&mut session, &mut Lines, Size { width: 400.0, height: 700.0 }).unwrap();
    let mut nodes = page.access(&session, &Unattended).unwrap();
    assert!(nodes.iter().all(|node| !node.focused));
    let focused = |nodes: &[loom_runtime::access::AccessNode]| {
        nodes.iter().enumerate().filter(|(_, node)| node.focused).map(|(at, _)| at).collect::<Vec<_>>()
    };
    let button = nodes.iter().position(|node| node.role == Role::Button).unwrap();
    let instance = nodes[button].instance;
    page.mark_focus(&mut nodes, Some(instance), None);
    assert_eq!(focused(&nodes), [button]);
    let first = nodes.iter().position(|node| node.role != Role::StaticText).unwrap();
    page.mark_focus(&mut nodes, None, Some(0));
    assert_eq!(focused(&nodes), [first]);
    nodes[button].on = Some(true);
    page.mark_focus(&mut nodes, None, Some(0));
    assert_eq!(focused(&nodes), [button]);
    page.mark_focus(&mut nodes, Some(instance), Some(0));
    assert_eq!(focused(&nodes), [button]);
}

#[test]
fn roles_have_the_names_that_documents_use() {
    assert_eq!(Role::named("switch"), Some(Role::Toggle));
    assert_eq!(Role::named("checkbox"), Role::named("checkBox"));
    assert_eq!(Role::named("sensitive"), Some(Role::StaticText));
    assert_eq!(Role::named("none"), None);
    assert!(Role::exposes_children("tabGroup"));
    assert!(!Role::exposes_children("group"));
    assert!(Role::RadioButton.holds_state() && !Role::Slider.holds_state());
}

#[test]
fn a_text_label_follows_the_current_words_and_the_current_host() {
    use loom_runtime::model::SlotId;
    use loom_runtime::session::{Event, Input};

    let document = decode(PAGE, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    for (title, expected) in [("  First ›\u{200b}", "First ›"), ("\t第二行\n", "第二行")] {
        session.step(&[Event::Set(SlotId(1), Input::Text(title))]).unwrap();
        page.show(&mut session, &mut Lines, Size { width: 400., height: 700. }).unwrap();
        let plain = page.access(&session, &Unattended).unwrap();
        let menu = page.access(&session, &Menus).unwrap();
        let at = plain.iter().position(|node| node.label == expected).unwrap();
        assert_eq!(plain[at].role, Role::StaticText);
        assert_eq!(menu[at].role, Role::Group);
        assert_eq!(menu[at].label, expected);
        assert_eq!(plain, page.access(&session, &Unattended).unwrap());
    }
}
