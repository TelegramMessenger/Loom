use super::*;
use crate::page::{Output, motion_tests, step};
use std::cell::Cell;

fn update(name: &str) -> bool {
    thread_local! { static SENT: Cell<bool> = const { Cell::new(false) }; }
    extern "C" fn note(target: usize, event: u32, id: u64, _: u64, _: u32, _: &Style, _: *const u8, _: usize, _: *const u64, _: usize) -> bool {
        if event == 2 && id == target as u64 { SENT.set(true); }
        true
    }
    let page = motion_tests::page(include_str!("../../../runtime/tests/fixtures/shader-update.txt").trim());
    let display = open().id;
    let state = find::<Mutex<Presenter>>(display).unwrap();
    let shader = || {
        let state = state.lock().unwrap();
        let (id, node) = state.previous.nodes.iter().find(|(_, n)| n.name == name).unwrap();
        (*id, node.instance)
    };
    assert_eq!(present(display, page, 2., 0, note), Some(1));
    let (id, before) = shader();
    SENT.set(false);
    let update = motion_tests::packet(Some(true), None);
    assert_eq!(step(page, Some(&update), Output::Advance).state, crate::DONE);
    assert_eq!(present(display, page, 2., id as usize, note), Some(1));
    let (after_id, after) = shader();
    assert_eq!(id, after_id);
    assert_eq!(before != after, name == "aurora");
    assert!(crate::free(display) && crate::free(page));
    SENT.get()
}

#[test]
fn replacing_thirty_glyph_instances_and_the_atlas_with_eight_letters_updates_the_title() {
    assert!(update("walletAmountGlyph"));
}

#[test]
fn changing_only_the_bevel_pass_scale_updates_the_card() {
    assert!(update("walletCardClear"));
}

#[test]
fn an_index_change_alone_does_not_update_the_shader() {
    assert!(!update("aurora"));
}
