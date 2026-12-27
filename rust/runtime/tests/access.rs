#![forbid(unsafe_code)]
use loom_runtime::access::{AccessHost, Role, Unattended};
use loom_runtime::binary::DecodeProfile;
use loom_runtime::controls::{actions::Tap, batch::{Input, TimedInput}};
use loom_runtime::document::decode;
use loom_runtime::host::Effect;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::page::{PageLayout, TextHost, TextItem};
use loom_runtime::model::{Trust, Value};
use loom_runtime::page::{AccessAction, Page, Surface};
use loom_runtime::session::Session;

const PAGE: &[u8] = include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb");

struct Lines;

impl AccessHost for Lines {}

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
    let nodes = page.access(&session, &Unattended, None).unwrap();
    assert!(nodes.iter().any(|node| node.role == Role::StaticText));
    assert!(nodes.iter().any(|node| node.role == Role::Button && !node.label.is_empty()));
    for (at, node) in nodes.iter().enumerate() {
        assert!(node.parent.is_none_or(|parent| (parent as usize) < at));
        assert!(node.enabled);
    }
    let menus = page.access(&session, &Menus, None).unwrap();
    assert!(menus.iter().any(|node| node.role == Role::Group));
    assert_eq!(menus.len(), nodes.len());
}

#[test]
fn the_focused_or_spoken_element_marks_one_node() {
    let document = decode(PAGE, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    page.show(&mut session, &mut Lines, Size { width: 400.0, height: 700.0 }).unwrap();
    let mut nodes = page.access(&session, &Unattended, None).unwrap();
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
        let plain = page.access(&session, &Unattended, None).unwrap();
        let menu = page.access(&session, &Menus, None).unwrap();
        let at = plain.iter().position(|node| node.label == expected).unwrap();
        assert_eq!(plain[at].role, Role::StaticText);
        assert_eq!(menu[at].role, Role::Group);
        assert_eq!(menu[at].label, expected);
        assert_eq!(plain, page.access(&session, &Unattended, None).unwrap());
    }
}

const ROW_WITH_CONTROLS: &str = "4c4f4f4d04001200026f6e06616363657074076465636c696e6504686f6c6403726f7704416e6e6106416363657074066d656469756d0a616363656e745465787406616363656e740c706f696e74696e6748616e64074465636c696e65044e6f746504486f6c640648696464656e046e6f6e65044c6173740001010200000501040200010403000104040000010405000c0300010000050600030002000005071b0003020007000a2303001900031a1a00050812000509040003180500030c1100050a130003105100040ad7a3703d0aef3fb500050b01010300020000050c23030100080001250200000900012100050d000300020000050e750302000300030000050f4500051023030300010002010003002303040700020304050607030002000005111b0003020007000a2303031900031a1a00050812000509040003180500030c1100050a130003105100040ad7a3703d0aef3fb500050b01090000010100030002080a0b00000700";
const TWO_ROWS_AND_ONE_INSIDE: &str = "4c4f4f4d04000a00026f6e04416e6e6106416363657074066d656469756d0a616363656e745465787406616363656e740c706f696e74696e6748616e6405426f726973044d75746500010102000001000a0300010000050200030002000005031b0003020007000a2303001900031a1a00050412000505040003180500030c11000506130003105100040ad7a3703d0aef3fb500050701010100020100030023030002000203000100000508000300010000050900080001250200000100020100030023030002050601000201000300230300020407000001010003000203080900000700";
const ROW_WITH_A_SILENT_FIELD: &str = "4c4f4f4d0400050003726f7704416e6e6106536561726368046e6f6e65000000000101040100040300010000050200090001210005030001000201000300450005040101010002010003002303000200020300000700";

fn compiled(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect()
}

fn tab(page: &mut Page<'_>) {
    let next = TimedInput { time: 0., event: Input::Traverse { forward: true } };
    page.step_inputs(&[], &[next], surface(), &mut Lines, |_, _, _| Tap::default()).unwrap();
}

fn surface() -> Surface {
    Surface { viewport: Size { width: 400., height: 700. }, accessibility: true, ..Surface::default() }
}

fn heard(page: &Page<'_>) -> (Vec<String>, Vec<usize>) {
    let nodes = page.snapshot().unwrap().access;
    let focused = nodes.iter().enumerate().filter(|(_, node)| node.focused).map(|(at, _)| at).collect();
    (nodes.iter().map(|node| node.label.clone()).collect(), focused)
}

fn pressed(page: &mut Page<'_>, row: u32) -> Vec<String> {
    let revision = page.snapshot().unwrap().revision;
    assert!(page.accessibility_action(revision, row, AccessAction::Press, Tap::default(), &mut Lines).unwrap());
    let session = page.snapshot().unwrap().session;
    session.effects().iter().map(|effect| match effect {
        Effect::Emit { name, .. } => session.values().string(*name).unwrap().to_owned(),
        _ => panic!("{effect:?}"),
    }).collect()
}

#[test]
fn a_row_with_controls_is_one_button_while_nothing_inside_it_has_the_focus() {
    let data = compiled(ROW_WITH_CONTROLS);
    let mut page = Page::open_bytes(&data, Trust::App, &[], &[], surface(), &mut Lines).unwrap();
    let labels = ["Anna", "Last"].map(String::from).to_vec();
    assert_eq!(heard(&page), (labels.clone(), vec![]));
    tab(&mut page);
    assert_eq!(heard(&page), (labels.clone(), vec![0]));
    assert_eq!(pressed(&mut page, 0), ["row"]);
    for _ in 0..6 {
        tab(&mut page);
    }
    assert_eq!(heard(&page), (labels, vec![1]));
}

#[test]
fn a_focused_control_inside_a_tappable_row_is_heard_and_pressed() {
    let data = compiled(ROW_WITH_CONTROLS);
    let mut page = Page::open_bytes(&data, Trust::App, &[], &[], surface(), &mut Lines).unwrap();
    tab(&mut page);
    let controls: [(&str, Role, Option<&[&str]>); 5] = [
        ("Accept", Role::Button, Some(&["accept"])),
        ("Decline", Role::Button, Some(&["decline"])),
        ("Anna", Role::CheckBox, Some(&[])),
        ("Note", Role::TextField, None),
        ("Hold", Role::StaticText, None),
    ];
    for (label, role, sent) in controls {
        tab(&mut page);
        assert_eq!(heard(&page), (["Anna", label, "Last"].map(String::from).to_vec(), vec![1]));
        let control = &page.snapshot().unwrap().access[1];
        assert_eq!((control.role, control.parent), (role, Some(0)));
        if let Some(sent) = sent {
            assert_eq!(pressed(&mut page, 1), sent);
        }
    }
    assert_eq!(page.snapshot().unwrap().session.state()[0], Value::Bool(false));
}

#[test]
fn a_focused_field_that_is_silent_for_a_screen_reader_stays_unnamed_inside_its_row() {
    let data = compiled(ROW_WITH_A_SILENT_FIELD);
    let mut page = Page::open_bytes(&data, Trust::App, &[], &[], surface(), &mut Lines).unwrap();
    for _ in 0..2 {
        tab(&mut page);
        assert_eq!(heard(&page), (vec!["Anna".to_owned()], vec![0]));
    }
}

#[test]
fn a_focused_control_belongs_to_the_outer_row_that_holds_it() {
    let data = compiled(TWO_ROWS_AND_ONE_INSIDE);
    let mut page = Page::open_bytes(&data, Trust::App, &[], &[], surface(), &mut Lines).unwrap();
    let steps: [(&[&str], usize, Option<u32>); 5] = [
        (&["Anna", "Boris"], 0, None),
        (&["Anna", "Accept", "Boris"], 1, Some(0)),
        (&["Anna", "Boris"], 1, None),
        (&["Anna", "Boris", "Mute"], 2, Some(1)),
        (&["Anna", "Boris", "Boris"], 2, Some(1)),
    ];
    for (labels, focused, parent) in steps {
        tab(&mut page);
        assert_eq!(heard(&page), (labels.iter().map(|label| label.to_string()).collect(), vec![focused]));
        assert_eq!(page.snapshot().unwrap().access[focused].parent, parent);
    }
}
