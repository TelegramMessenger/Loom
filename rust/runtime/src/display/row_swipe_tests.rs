use crate::{
    access::AccessHost,
    controls::{
        Point,
        batch::{Input, TimedInput},
        wheel::Phase,
    },
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{TextHost, TextItem},
    },
    model::Trust,
    page::{Page, Surface},
    session::{Event, Input as Argument},
};
use std::collections::BTreeMap;

struct Host(BTreeMap<&'static str, Size>);

impl AccessHost for Host {}

impl TextHost for Host {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer { size: self.0[item.text], reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

fn state(page: &Page<'_>) -> (String, Vec<f64>) {
    let shown = page.snapshot().unwrap();
    let session = shown.session;
    let log = session.values().text(session.state()[0]).unwrap().replace(' ', ",");
    let rows = session.instances().iter().enumerate().filter_map(|(i, instance)| {
        let properties = instance.properties.slice(session.properties()).unwrap();
        properties.iter().any(|p| p.key == 137).then(|| {
            let row = shown.layout.row_flight(shown.layout.element(i).unwrap());
            row.map_or(0., |row| row.offset())
        })
    });
    (log, rows.collect())
}

#[test]
fn rows_answer_swipes_as_in_the_recording_of_swift() {
    let text = include_str!("../../tests/fixtures/row-swipes.txt");
    let (document, text) = text.split_once('\n').unwrap();
    let (titles, cases) = text.split_once("\ncase ").unwrap();
    let byte = |i| u8::from_str_radix(&document[i..i + 2], 16).unwrap();
    let document: Vec<u8> = (0..document.len()).step_by(2).map(byte).collect();
    let titles = titles.split(';').map(|title| {
        let mut words = title.rsplitn(3, ' ');
        let mut size = || words.next().unwrap().parse().unwrap();
        let (height, width) = (size(), size());
        (words.next().unwrap(), Size { width, height })
    });
    let mut host = Host(titles.collect());
    let mut wrong = Vec::new();
    for case in cases.split("\ncase ") {
        let (name, steps) = case.split_once('\n').unwrap();
        let mut surface = Surface {
            viewport: Size { width: 400., height: 420. },
            now: 1.,
            right_to_left: name.contains(" true "),
            reduces_motion: name.ends_with(" true"),
            ..Default::default()
        };
        let mut page = Page::open_bytes(&document, Trust::App, &[], &[], surface, &mut host).unwrap();
        for step in steps.lines() {
            let mut parts = step.split(" | ");
            let action: Vec<_> = parts.next().unwrap().split(' ').collect();
            let number = |i: usize| action[i].parse::<f64>().unwrap();
            surface.now += if action[0] == "wait" { number(1) } else { 0.016 };
            if action[0] == "work" {
                let work = Event::Handler("work", &[Argument::Bool(action[1] == "true")]);
                page.step(&[work], &[], surface, &mut host).unwrap();
            } else {
                page.step(&[], &[], surface, &mut host).unwrap();
            }
            if action[0] == "wheel" {
                let event = Input::Wheel {
                    point: Point { x: 200., y: number(1) * 70. + 35. },
                    dx: number(2),
                    dy: number(3),
                    phase: match action[4] {
                        "began" => Phase::Began,
                        "changed" => Phase::Changed,
                        _ => Phase::Ended,
                    },
                    momentum: Phase::None,
                    precise: true,
                    modifiers: 0,
                    inverted: true,
                };
                let input = TimedInput { time: surface.now, event };
                page.step_inputs(&[], &[input], surface, &mut host, |_, _, _| unreachable!()).unwrap();
            }
            let log = parts.next().unwrap();
            let places: Vec<f64> = parts.next().unwrap().split(' ').map(|x| x.parse().unwrap()).collect();
            let shown = state(&page);
            let near = |(a, b): (&f64, &f64)| (a - b).abs() < 1e-6;
            if shown.0 != log || shown.1.len() != places.len() || !shown.1.iter().zip(&places).all(near) {
                wrong.push(format!("{name}: {step}, here {shown:?}"));
                break;
            }
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}
