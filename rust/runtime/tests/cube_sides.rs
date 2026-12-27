#![forbid(unsafe_code)]
use loom_runtime::{
    access::AccessHost,
    controls::{Point, batch::{Change, Input as Touch, TimedInput}},
    display::{Effect, Step},
    layout::{box_model::Size, engine::TextAnswer, page::{TextHost, TextItem}, tree::Kind},
    model::Trust,
    page::{Page, Snapshot, Surface},
    session::{Event, Input},
};

struct Host;

impl AccessHost for Host {}
impl TextHost for Host {
    fn text(&mut self, _: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer { size: Size::default(), reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

fn shown(view: &Snapshot<'_, '_>) -> (Vec<u32>, usize) {
    let commands = &view.display.drawing().unwrap().commands;
    let media = commands.iter().filter(|command| matches!(command.step, Step::Control { kind: Kind::Media, .. }));
    let turned = commands.iter().filter(|command| matches!(command.step, Step::Group { effect: Effect::Project { .. }, .. }));
    (media.map(|command| command.instance).collect(), turned.count())
}

fn tapped(page: &mut Page<'_>, x: f64, surface: Surface) -> Option<u32> {
    let point = Point { x, y: 40. };
    let events = [Touch::Press { point }, Touch::Release { point, window_local: None, cancelled: false }];
    let inputs = events.map(|event| TimedInput { time: surface.now, event });
    let (_, changes) = page.step_inputs(&[], &inputs, surface, &mut Host, |_, _, _| unreachable!()).unwrap();
    changes.iter().find_map(|change| match change {
        Change::Activate { instance, .. } => Some(*instance),
        _ => None,
    })
}

#[test]
fn a_settling_cube_turns_and_only_the_side_in_front_is_drawn_and_tapped() {
    let hex = include_str!("fixtures/cube-sides.txt").trim();
    let data: Vec<u8> = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
    let mut surface = Surface { viewport: Size { width: 200., height: 80. }, now: 1., ..Surface::default() };
    let mut page = Page::open_bytes(&data, Trust::App, &[], &[], surface, &mut Host).unwrap();
    let (rest, turned) = shown(&page.snapshot().unwrap());
    let &[front, small] = &rest[..] else { panic!("two pictures at rest: {rest:?}") };
    assert_eq!(turned, 0);
    assert_eq!(tapped(&mut page, 150., surface), Some(front));
    let start = page.step(&[Event::Handler("turn", &[Input::Double(1.)])], &[], surface, &mut Host).unwrap();
    assert!(start.moves_on);
    assert_eq!(shown(&start).0, rest);
    surface.now = 1.125;
    let half = page.step(&[], &[], surface, &mut Host).unwrap();
    assert!(half.moves_on);
    let (both, turned) = shown(&half);
    assert_eq!((both.len(), both[0], both[2], turned), (3, front, small, 2));
    surface.now = 1.5;
    let end = page.step(&[], &[], surface, &mut Host).unwrap();
    assert!(!end.moves_on);
    assert_eq!(shown(&end).0, [both[1], small]);
    assert_eq!(tapped(&mut page, 150., surface), Some(both[1]));
    assert_eq!(tapped(&mut page, 100., surface), Some(small));
}
