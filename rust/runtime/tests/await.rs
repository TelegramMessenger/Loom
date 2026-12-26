#![forbid(unsafe_code)]
use loom_runtime::{
    binary::DecodeProfile,
    document::{Action, ActionOp, Continuation, Document, Handler, HostCall, Instruction, decode},
    host::{Binding, Effect, Kind},
    model::*,
    session::{Event, Input, Session},
};

fn fixture(bytes: &[u8], race: bool) -> Document<'_> {
    let mut doc = decode(bytes, DecodeProfile::Bundled).unwrap();
    let p = &mut doc.program;
    p.instructions = vec![Instruction::Slot(SlotId(0)), Instruction::Local(0)];
    p.expressions = vec![
        TableRange { start: 0, count: 1 },
        TableRange { start: 1, count: 1 },
    ];
    p.branches = (0..2)
        .map(|_| HostCall {
            function: 0,
            arguments: TableRange::default(),
        })
        .collect();
    let site = Continuation {
        timeout: None,
        result_local: Some(0),
        resume: Some(ActionId(1)),
        error_local: Some(0),
        on_error: Some(ActionId(1)),
    };
    p.operations = vec![
        ActionOp::AwaitGroup(race, TableRange { start: 0, count: 2 }, site),
        ActionOp::Set(SlotId(0), ExprId(1)),
    ];
    p.actions = (0..2)
        .map(|i| Action {
            ops: TableRange { start: i, count: 1 },
            exclusive: i == 0,
        })
        .collect();
    doc.handlers = vec![Handler {
        name: doc.slots[0].name,
        parameters: 0,
        action: ActionId(0),
    }];
    doc
}

#[test]
fn exclusive_groups_preserve_order_cancel_losers_and_ignore_late_replies() {
    let hex = "4c4f4f4d0400030001730c746578742e6d65617375726500010105000102010301000d00010901010001030001000100000000000700";
    let bytes: Vec<_> = (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect();
    let binding = Binding {
        name: "text.measure",
        kind: Kind::Async,
        access: Trust::App,
        min_arguments: 0,
        max_arguments: 0,
        replies: &[],
    };
    for race in [false, true] {
        let mut s =
            Session::open_with_host(fixture(&bytes, race), Trust::App, &[], &[binding]).unwrap();
        s.step(&[Event::Handler("s", &[]), Event::Handler("s", &[])])
            .unwrap();
        assert!(matches!(
            s.effects(),
            [
                Effect::Await {
                    request: 1,
                    branch: 0,
                    ..
                },
                Effect::Await {
                    request: 1,
                    branch: 1,
                    ..
                }
            ]
        ));
        s.step(&[Event::Reply {
            request: 1,
            branch: 1,
            answer: Ok(Input::Int(22)),
        }])
        .unwrap();
        if race {
            assert!(matches!(
                s.effects(),
                [Effect::CancelAwait {
                    request: 1,
                    branch: 0
                }]
            ));
        }
        s.step(&[Event::Reply {
            request: 1,
            branch: 0,
            answer: Ok(Input::Int(11)),
        }])
        .unwrap();
        assert_eq!(
            s.values().text(s.state()[0]).unwrap(),
            if race { "22" } else { "[11, 22]" }
        );
        s.step(&[Event::Handler("s", &[]), Event::Clock(60.0)])
            .unwrap();
        assert_eq!(s.values().text(s.state()[0]).unwrap(), "timeout");
        assert!(matches!(
            s.effects().last(),
            Some(Effect::CancelAwait {
                request: 2,
                branch: 1
            })
        ));
    }
}
