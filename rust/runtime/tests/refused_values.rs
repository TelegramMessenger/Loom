#![forbid(unsafe_code)]

use loom_runtime::{
    access::AccessHost,
    controls::{
        Point,
        actions::Tap,
        batch::{Input as Control, TimedInput},
        field::TextEdit,
        field_display::FieldUpdate,
    },
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{TextHost, TextItem},
        tree::Kind,
    },
    model::Trust,
    page::{Page, Surface},
    session::{Event, Input},
};

const PAGE: &str = include_str!("fixtures/refused-values.txt");
const SIZE: Size = Size {
    width: 420.,
    height: 300.,
};
const CHANGE: u16 = 36;

struct Host;

impl AccessHost for Host {}

impl TextHost for Host {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        let size = Size {
            width: item.text.len() as f64 * 7.,
            height: 16.,
        };
        TextAnswer {
            size,
            reusable: true,
        }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

struct Dice(u64);

impl Dice {
    fn roll(&mut self, sides: u64) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 33) % sides
    }
}

fn shown(page: &Page<'_>) -> (String, String) {
    let snap = page.snapshot().unwrap();
    let values = snap.session.values();
    let state = snap
        .session
        .state()
        .iter()
        .map(|&value| values.text(value).unwrap());
    let state = state.collect::<Vec<_>>().join(" ");
    (
        state,
        format!("{:?}{:?}", snap.display.layers, snap.display.ops),
    )
}

fn fields(page: &Page<'_>) -> Vec<u32> {
    let instances = page
        .snapshot()
        .unwrap()
        .session
        .instances()
        .iter()
        .enumerate();
    let fields = instances.filter(|(_, i)| i.kind == Kind::TextField as u8);
    fields.map(|(at, _)| at as u32).collect()
}

fn input(dice: &mut Dice, held: &mut bool, point: Point) -> Control<'static> {
    let roll = dice.roll(12);
    let pressed = std::mem::replace(held, if *held { roll > 2 } else { roll < 9 });
    match (pressed, roll) {
        (false, 0..9) => Control::ClickPress { point, clicks: 1 },
        (true, 0..3) => Control::Release {
            point,
            window_local: Some(point),
            cancelled: roll == 0,
        },
        (true, 3..11) => Control::MovePress {
            point,
            threshold: 3.,
        },
        (_, 9) => Control::Traverse { forward: true },
        (_, 10) => Control::Hover {
            point,
            leave_local: None,
            content_changed: false,
        },
        _ => Control::Key(["left", "right", "space"][dice.roll(3) as usize]),
    }
}

#[test]
fn a_page_that_refuses_a_value_shows_what_a_full_rebuild_shows() {
    let data: Vec<_> = (0..PAGE.trim().len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&PAGE[at..at + 2], 16).unwrap())
        .collect();
    let tap = |_: u32, local: Option<Point>, _: bool| Tap {
        local: local.unwrap_or_default(),
        window: Point::default(),
        modifiers: 0,
    };
    let (mut refused, mut taken) = (0, 0);
    for seed in 0..24 {
        let mut dice = Dice(seed);
        let mut surface = Surface {
            viewport: SIZE,
            row_keep: Some(4.),
            ..Surface::default()
        };
        let mut open =
            || Page::open_bytes(&data, Trust::App, &[], &[], surface, &mut Host).unwrap();
        let (mut page, mut full) = (open(), open());
        let (mut held, mut point) = (false, Point::default());
        for step in 0..150 {
            surface.now += 1. / 60.;
            if !held {
                point.y = 10. + dice.roll(8) as f64 * 20.;
            }
            point.x = dice.roll(310) as f64;
            let typed = ["", "a", "an", "Anna", "Boris"][dice.roll(5) as usize];
            let edit = TextEdit::new(typed, typed.len(), false);
            let field = fields(&page)[dice.roll(2) as usize];
            let arguments = [Input::Text(typed)];
            let limit = [Input::Double(dice.roll(10) as f64 / 10.)];
            let (events, event) = match dice.roll(12) {
                0 => (
                    vec![Event::Handler("limits", &limit)],
                    input(&mut dice, &mut held, point),
                ),
                1 => (vec![], Control::Focus(Some(field))),
                2 | 3 => {
                    let identity =
                        page.snapshot().unwrap().session.instances()[field as usize].identity;
                    let change = Event::ActivateWith {
                        instance: field,
                        property: CHANGE,
                        arguments: &arguments,
                    };
                    (
                        vec![change],
                        Control::Field(FieldUpdate {
                            identity,
                            edit: &edit,
                            key_window: true,
                        }),
                    )
                }
                _ => (vec![], input(&mut dice, &mut held, point)),
            };
            let before = shown(&page).0;
            let inputs = [TimedInput {
                time: surface.now,
                event,
            }];
            let changes = |page: &mut Page<'_>| {
                let (_, changes) = page
                    .step_inputs(&events, &inputs, surface, &mut Host, tap)
                    .unwrap();
                format!("{changes:?}")
            };
            let told = changes(&mut page);
            assert_eq!(told, changes(&mut full), "seed {seed}, step {step}");
            full.step(&[Event::Refresh], &[], surface, &mut Host)
                .unwrap();
            let after = shown(&page);
            assert_eq!(after, shown(&full), "seed {seed}, step {step}");
            if ["Slider", "Activate", "Adjust"]
                .iter()
                .any(|sent| told.contains(sent))
            {
                if before == after.0 {
                    refused += 1
                } else {
                    taken += 1
                }
            }
        }
    }
    assert!(refused > 100 && taken > 100, "{refused} {taken}");
}
