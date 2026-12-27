use crate::display::Effects;
use crate::display::effects::key;
use crate::layout::page::PageLayout;
use crate::layout::tree::Kind;
use crate::session::{EvaluatedProperty, Input};
use crate::values::{Arena, Values};

fn stays_bare(key: u16, input: Input<'_>) -> bool {
    let constants = crate::binary::Constants::default();
    let mut arena = Arena::default();
    let value = input.value(&constants, &mut arena).unwrap();
    let values = Values { constants: &constants, arena: &arena };
    let mut page = PageLayout::default();
    let element = page.layout.tree.create_default(Kind::Rect);
    page.paints.resize(element as usize + 1, Default::default());
    assert!(page.is_bare_fill(element));
    let props = [EvaluatedProperty { key, value, action: None, binding: None }];
    let effects = Effects::read(values, &mut page.theme, Kind::Rect, &props, &page.limits).unwrap();
    page.effects.insert(element, effects.unwrap_or_default().into());
    page.is_bare_fill(element)
}

#[test]
fn a_set_look_ends_a_bare_fill_even_when_it_draws_nothing() {
    let color = Input::Text("#4d93c9");
    for (name, key, value) in [
        ("plain shadow", key::SHADOW, Input::Double(8.)),
        ("clear shadow", key::SHADOW_STYLE, Input::Record(&[("color", Input::Text("#00000000"))])),
        ("shadow without opacity", key::SHADOW_STYLE, Input::Record(&[("opacity", Input::Double(0.))])),
        ("gradient", key::GRADIENT, Input::Record(&[("colors", Input::List(&[color, color]))])),
        ("one color", key::GRADIENT, Input::List(&[color])),
        ("gradient without colors", key::GRADIENT, Input::Record(&[("colors", Input::List(&[]))])),
        ("path", key::PATH_DATA, Input::Text("M0 0L4 0L4 4Z")),
        ("blend", key::BLEND, Input::Text("multiply")),
        ("backdrop", key::BACKDROP, Input::Record(&[("blur", Input::Double(8.))])),
        ("glass", key::BACKDROP, Input::Text("glass")),
        ("border sides", key::BORDER_SIDES, Input::Record(&[("top", Input::Double(2.))])),
    ] {
        assert!(!stays_bare(key, value), "{name}");
    }
}

#[test]
fn looks_around_the_fill_keep_it_bare() {
    for (name, key, value) in [
        ("no shadow", key::SHADOW, Input::Double(0.)),
        ("null shadow", key::SHADOW_STYLE, Input::Null),
        ("null gradient", key::GRADIENT, Input::Null),
        ("null backdrop", key::BACKDROP, Input::Null),
        ("empty path", key::PATH_DATA, Input::Text("")),
        ("normal blend", key::BLEND, Input::Text("")),
        ("blur", key::BLUR, Input::Double(3.)),
        ("mask", key::MASK, Input::Record(&[("image", Input::Text("bubble.out"))])),
    ] {
        assert!(stays_bare(key, value), "{name}");
    }
}

#[test]
fn a_border_or_a_child_ends_a_bare_fill() {
    let mut page = PageLayout::default();
    let element = page.layout.tree.create_default(Kind::Rect);
    let child = page.layout.tree.create_default(Kind::Rect);
    page.paints.resize(child as usize + 1, Default::default());
    page.paints[element as usize].border = 1.;
    assert!(!page.is_bare_fill(element));
    page.paints[element as usize].border = 0.;
    assert!(page.is_bare_fill(element));
    page.layout.tree.set_children(element, &[child]);
    assert!(!page.is_bare_fill(element));
}
