#![forbid(unsafe_code)]

use loom_runtime::{
    binary::DecodeProfile,
    document::decode,
    host::Effect,
    identity::InstanceId,
    model::{SlotId, Trust, Value},
    session::{Event, Input, Session},
    values::Values,
};

const PAGE: &str = include_str!("fixtures/narrow-updates.txt");

const HANDLERS: [&str; 13] = [
    "marks", "pair", "opens", "keys", "counts", "sees", "closes", "tells", "glides", "later",
    "renames", "chooses", "same",
];

fn data() -> Vec<u8> {
    let hex = PAGE.trim();
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect()
}

fn describe(values: Values<'_>, value: Value) -> String {
    match value {
        Value::String(id) => format!("{:?}", values.string(id).unwrap()),
        Value::List(id) => {
            let items = values.list(id).unwrap();
            let items: Vec<_> = items.iter().map(|&v| describe(values, v)).collect();
            format!("[{}]", items.join(", "))
        }
        Value::Record(id) => {
            let (keys, fields) = values.record(id).unwrap();
            let fields: Vec<_> = keys
                .iter()
                .zip(fields)
                .map(|(&k, &v)| format!("{}: {}", values.string(k).unwrap(), describe(values, v)))
                .collect();
            format!("{{{}}}", fields.join(", "))
        }
        other => format!("{other:?}"),
    }
}

fn state(page: &Session<'_>) -> Vec<String> {
    let describe = |v: &Value| describe(page.values(), *v);
    let mut all: Vec<_> = page.state().iter().map(describe).collect();
    all.push(format!(
        "{} {:?}",
        page.animation_ms(),
        page.next_deadline()
    ));
    all.extend(page.effects().iter().map(|effect| match effect {
        Effect::Emit { name, args } => {
            let args: Vec<_> = args.iter().map(describe).collect();
            format!("{name:?} {args:?}")
        }
        other => panic!("{other:?}"),
    }));
    all
}

fn tree(page: &Session<'_>) -> Vec<String> {
    let elements = page.instances().iter().map(|i| {
        let properties = i.properties.slice(page.properties()).unwrap().iter();
        let properties: Vec<_> = properties
            .map(|p| {
                let value = describe(page.values(), p.value);
                format!("{}: {value} {:?} {:?}", p.key, p.action, p.binding)
            })
            .collect();
        let key = i.row_key.map(|key| describe(page.values(), key));
        let (id, kind, parent) = (i.identity, i.kind, i.parent);
        format!(
            "{id:?} {kind} {parent:?} {:?} {key:?} {properties:?}",
            i.row_index
        )
    });
    elements.collect()
}

const TAP: u16 = 35;
const HOVER: u16 = 160;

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

fn holders(page: &Session<'_>, property: u16) -> Vec<u32> {
    let holds = |i: &loom_runtime::session::Instance| {
        let mut properties = i.properties.slice(page.properties()).unwrap().iter();
        properties.any(|p| p.key == property && p.action.is_some())
    };
    let instances = page.instances().iter().enumerate();
    instances
        .filter(|(_, i)| holds(i))
        .map(|(at, _)| at as u32)
        .collect()
}

fn rows(page: &Session<'_>) -> (InstanceId, u32) {
    let mut lists = page.instances().iter();
    lists
        .find_map(|i| Some((i.identity, page.lazy_rows(i.identity)?.0)))
        .unwrap()
}

#[test]
fn random_actions_leave_what_a_full_rebuild_leaves() {
    let data = data();
    let open = || {
        let document = decode(&data, DecodeProfile::Bundled).unwrap();
        let mut page = Session::open(document, Trust::App).unwrap();
        let (list, count) = rows(&page);
        page.step(&[Event::Rows(list, 0..count)]).unwrap();
        page
    };
    let mut narrow = 0;
    for seed in 0..40 {
        let mut dice = Dice(seed);
        let (mut page, mut full) = (open(), open());
        let mut clock = 0.0;
        for step in 0..100 {
            let arguments = [Input::Int(dice.roll(9) as i64)];
            let hovering = [Input::Bool(dice.roll(3) > 0)];
            let mut events = Vec::new();
            for _ in 0..1 + dice.roll(8) / 7 {
                let tapped = holders(&page, TAP);
                let instance = tapped.get(dice.roll(5) as usize).copied();
                events.push(match (dice.roll(13), instance) {
                    (0, Some(instance)) => Event::Activate {
                        instance,
                        property: TAP,
                    },
                    (1..=3, Some(instance)) => Event::ActivateWith {
                        instance,
                        property: HOVER,
                        arguments: &hovering,
                    },
                    (4, _) => Event::Set(SlotId(1), arguments[0]),
                    (5 | 6, _) => {
                        clock += 0.1;
                        Event::Clock(clock)
                    }
                    (0..=3 | 7, _) => {
                        let (list, count) = rows(&page);
                        Event::Rows(list, 0..count)
                    }
                    _ => Event::Handler(HANDLERS[dice.roll(13) as usize], &arguments),
                });
            }
            let before = tree(&page);
            let (place, revision) = (page.instances().as_ptr(), page.revision());
            page.step(&events).unwrap();
            let named = format!("seed {seed}, step {step}");
            events.push(Event::Refresh);
            full.step(&events).unwrap();
            assert_eq!(state(&page), state(&full), "{named}");
            let after = tree(&page);
            assert_eq!(after, tree(&full), "{named}");
            narrow += u32::from(page.instances().as_ptr() == place && page.revision() > revision);
            if let Some(changed) = page.changed() {
                assert_eq!(before.len(), after.len(), "{named}");
                for (at, _) in before
                    .iter()
                    .zip(&after)
                    .enumerate()
                    .filter(|(_, (a, b))| a != b)
                {
                    let known = changed.contains(&(at as u32)) || page.instances()[at].kind == 15;
                    assert!(known, "{named}, element {at}");
                }
            }
        }
    }
    assert!(narrow > 1000, "{narrow}");
}
