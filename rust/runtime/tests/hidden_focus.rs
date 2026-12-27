#![forbid(unsafe_code)]
use loom_runtime::access::AccessHost;
use loom_runtime::controls::{actions::Tap, batch::{Input, TimedInput}};
use loom_runtime::host::Effect;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::page::{TextHost, TextItem};
use loom_runtime::model::{SlotId, Trust};
use loom_runtime::page::{Page, Surface};
use loom_runtime::session::{Event, Input as Given};

const PAGER: &str = "4c4f4f4d04000c00047061676506616363657074076465636c696e65046c61737406416363657074066d656469756d0a616363656e745465787406616363656e740c706f696e74696e6748616e64074465636c696e65044c617374000101030000000301040200010403000104040008030002000005051b0003020007000a2303001900031a1a00050612000507040003180500030c11000508130003105100040ad7a3703d0aef3fb500050901000300020000050a1b0003020007000a2303011900031a1a00050612000507040003180500030c11000508130003105100040ad7a3703d0aef3fb500050901021e0004c000022502000a000390030b0003500201030300020000050b1b0003020007000a2303021900031a1a00050612000507040003180500030c11000508130003105100040ad7a3703d0aef3fb50005090105000001010003000204060700000700";
const FITS: &str = "4c4f4f4d04000a0006616363657074046c61737406416363657074066d656469756d0a616363656e745465787406616363656e740c706f696e74696e6748616e640553686f7274044c6173740000000002010401000104020008030002000005031b0003020007000b2303001900031a1a00050412000505040003180500030c11000506130003105100040ad7a3703d0aef3fb50005070a0003d804010001000101000300010103000100000508001b0000020203030002000005091b0003020007000a2303011900031a1a00050412000505040003180500030c11000506130003105100040ad7a3703d0aef3fb50005070105000001010003000204060700000700";
const HIDDEN: &str = "4c4f4f4d04000a0004676f6e6506616363657074046c61737406416363657074066d656469756d0a616363656e745465787406616363656e740c706f696e74696e6748616e64044c61737400010101000101010002010402000104030005030002000005041b0003020007000b2303001900031a1a00050512000506040003180500030c11000507130003105100040ad7a3703d0aef3fb50005082901000100030002000005091b0003020007000a2303011900031a1a00050512000506040003180500030c11000507130003105100040ad7a3703d0aef3fb50005080102000001010003000201030400000700";
const REMOVED: &str = "4c4f4f4d04000a0004676f6e6506616363657074046c61737406416363657074066d656469756d0a616363656e745465787406616363656e740c706f696e74696e6748616e64044c617374000101010001020100050002010402000104030007030002000005041b0003020007000a2303001900031a1a00050512000506040003180500030c11000507130003105100040ad7a3703d0aef3fb5000508010013000001010f00012601000102030002000005091b0003020007000a2303011900031a1a00050512000506040003180500030c11000507130003105100040ad7a3703d0aef3fb50005080104000001010003000203050600000700";

struct Lines;

impl AccessHost for Lines {}

impl TextHost for Lines {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer { size: Size { width: item.text.len() as f64 * 8.0, height: 16.0 }, reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size { width: 16.0, height: 16.0 }
    }
}

fn surface(width: f64, now: f64) -> Surface {
    Surface { viewport: Size { width, height: 300. }, reduces_motion: true, now, ..Surface::default() }
}

fn typed(page: &mut Page<'_>, event: Input<'static>, width: f64, now: f64) -> Vec<String> {
    page.step_inputs(&[], &[TimedInput { time: now, event }], surface(width, now), &mut Lines, |_, _, _| Tap::default()).unwrap();
    let session = page.snapshot().unwrap().session;
    session.effects().iter().map(|effect| match effect {
        Effect::Emit { name, .. } => session.values().string(*name).unwrap().to_owned(),
        _ => panic!("{effect:?}"),
    }).collect()
}

fn sent_by_space(hex: &str, change: Option<Given<'static>>, width: f64) -> Vec<String> {
    let data: Vec<u8> = (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect();
    let mut page = Page::open_bytes(&data, Trust::App, &[], &[], surface(400., 0.), &mut Lines).unwrap();
    assert!(typed(&mut page, Input::Traverse { forward: true }, 400., 0.).is_empty());
    assert_eq!(typed(&mut page, Input::Key("space"), 400., 0.), ["accept"]);
    let change: Vec<_> = change.into_iter().map(|given| Event::Set(SlotId(0), given)).collect();
    page.step(&change, &[], surface(width, 1.), &mut Lines).unwrap();
    page.step(&[], &[], surface(width, 3.), &mut Lines).unwrap();
    typed(&mut page, Input::Key("space"), width, 4.)
}

#[test]
fn space_does_not_press_a_button_whose_page_is_turned_away() {
    assert_eq!(sent_by_space(PAGER, Some(Given::Int(1)), 400.), [""; 0]);
}

#[test]
fn space_does_not_press_a_button_of_an_alternative_that_no_longer_fits() {
    assert_eq!(sent_by_space(FITS, None, 200.), [""; 0]);
}

#[test]
fn space_does_not_press_a_hidden_button() {
    assert_eq!(sent_by_space(HIDDEN, Some(Given::Bool(true)), 400.), [""; 0]);
}

#[test]
fn space_does_not_press_a_button_that_was_removed() {
    assert_eq!(sent_by_space(REMOVED, Some(Given::Bool(true)), 400.), [""; 0]);
}
