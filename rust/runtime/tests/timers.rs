#![forbid(unsafe_code)]
use loom_runtime::{
    binary::DecodeProfile,
    document::{Action, ActionOp, Handler, Instruction, TimerTarget, decode},
    model::{ActionId, ExprId, SlotId, TableRange, Trust, Value},
    session::{Event, Session},
};

#[test]
fn scheduled_actions_have_stable_handles_cancellation_and_keyed_replacement() {
    let bytes = fixture();
    for kind in 0..4 {
        let mut doc = decode(&bytes, DecodeProfile::Bundled).unwrap();
        let p = &mut doc.program;
        let delay = ExprId(p.expressions.len() as u32);
        p.expressions.push(TableRange {
            start: p.instructions.len() as u32,
            count: 1,
        });
        p.instructions.push(Instruction::Push(Value::Double(0.5)));
        let slot = SlotId(0);
        let body = TableRange { start: 0, count: 1 };
        p.operations = vec![
            ActionOp::Set(slot, ExprId(1)),
            ActionOp::Timer(
                kind,
                delay,
                (kind >= 2).then_some(ExprId(1)),
                TimerTarget::State(slot),
                body,
            ),
            ActionOp::CancelTimer(ExprId(0)),
        ];
        p.actions = (1..=2)
            .map(|start| Action {
                ops: TableRange { start, count: 1 },
                exclusive: false,
            })
            .collect();
        doc.handlers = vec![Handler {
            name: doc.slots[0].name,
            parameters: 0,
            action: ActionId(1),
        }];
        let mut page = Session::open(doc, Trust::App).unwrap();
        let tap = || Event::Activate {
            instance: 0,
            property: 35,
        };
        let text = |p: &Session<'_>| p.values().text(p.state()[0]).unwrap();
        page.step(&[tap(), Event::Clock(0.25)]).unwrap();
        if kind == 3 {
            assert_eq!(text(&page), "done");
            page.step(&[tap()]).unwrap();
            assert_eq!(text(&page), "done");
        } else {
            assert_eq!(text(&page), "loom-timer:1");
            if kind == 2 {
                page.step(&[tap(), Event::Clock(0.5)]).unwrap();
                assert_eq!(text(&page), "loom-timer:2");
            } else {
                page.step(&[Event::Handler("x", &[]), Event::Clock(1.0)])
                    .unwrap();
                assert_eq!(text(&page), "loom-timer:1");
                page.step(&[tap()]).unwrap();
            }
            page.step(&[Event::Clock(1.5)]).unwrap();
            assert_eq!(text(&page), "done");
        }
        assert!(page.step(&[Event::Clock(0.1)]).is_err());
    }
}

fn fixture() -> Vec<u8> {
    let hex = "4c4f4f4d04000300017804646f6e650001010500000201010001000502010100000101030002000100230300000000000700";
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect()
}

#[test]
fn millisecond_host_fires_at_the_sum_of_decimal_durations() {
    let bytes = fixture();
    let mut doc = decode(&bytes, DecodeProfile::Bundled).unwrap();
    let p = &mut doc.program;
    let delay = ExprId(p.expressions.len() as u32);
    p.expressions.push(TableRange {
        start: p.instructions.len() as u32,
        count: 1,
    });
    p.instructions.push(Instruction::Push(Value::Double(0.05)));
    let body = TableRange { start: 0, count: 1 };
    p.operations = vec![
        ActionOp::Set(SlotId(0), ExprId(1)),
        ActionOp::Timer(0, delay, None, TimerTarget::State(SlotId(0)), body),
    ];
    p.actions = vec![Action {
        ops: TableRange { start: 1, count: 1 },
        exclusive: false,
    }];
    let mut page = Session::open_with_environment(
        doc,
        Trust::App,
        &[],
        &[],
        loom_runtime::environment::Environment::default().with_millisecond_clock(),
    )
    .unwrap();
    page.step(&[
        Event::Clock(0.1),
        Event::Activate {
            instance: 0,
            property: 35,
        },
    ])
    .unwrap();
    assert_eq!(page.next_deadline(), Some(0.15));
    page.step(&[Event::Clock(0.149999)]).unwrap();
    assert_eq!(page.values().text(page.state()[0]).unwrap(), "loom-timer:1");
    page.step(&[Event::Clock(0.15)]).unwrap();
    assert_eq!(page.values().text(page.state()[0]).unwrap(), "done");
}
