#![forbid(unsafe_code)]
use loom_runtime::{
    binary::DecodeProfile,
    document::decode,
    model::{SlotId, Trust, Value},
    session::{Event, Input, Session},
    values::Error,
};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect()
}

#[test]
fn opens_on_swift_bytecode_and_updates_text_after_tap() {
    let data = bytes(
        "4c4f4f4d04000300017804646f6e650001010500000201010001000502010100000101030002000100230300000000000700",
    );
    let mut session =
        Session::open(decode(&data, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    assert_eq!(session.instances().len(), 1);
    assert_eq!(
        session
            .values()
            .text(session.properties()[0].value)
            .unwrap(),
        ""
    );
    session
        .step(&[Event::Activate {
            instance: 0,
            property: 35,
        }])
        .unwrap();
    assert_eq!(session.values().text(session.state()[0]).unwrap(), "done");
    assert_eq!(
        session
            .values()
            .text(session.properties()[0].value)
            .unwrap(),
        "done"
    );
    let pointer = session.instances().as_ptr();
    let rev = session.revision();
    session.step(&[]).unwrap();
    assert_eq!(session.revision(), rev);
    assert_eq!(session.instances().as_ptr(), pointer);
    assert_eq!(
        session.step(&[
            Event::Set(SlotId(0), Input::Text("other")),
            Event::Set(SlotId(2), Input::Null)
        ]),
        Err(Error::InvalidReference)
    );
    assert_eq!(session.values().text(session.state()[0]).unwrap(), "done");
    assert_eq!(session.revision(), rev);
}

#[test]
fn branch_and_integer_formatting_follow_slot_updates() {
    let data = bytes(
        "4c4f4f4d0a000200017800000101030200010801000003000609120b0701000003060607090101000103000100010000000000070000",
    );
    let mut session =
        Session::open(decode(&data, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    for (i, expected) in [
        (0, "false"),
        (1, "true"),
        (2, "true"),
        (3, "false"),
        (i64::MAX, "false"),
    ] {
        session
            .step(&[Event::Set(SlotId(0), Input::Int(i))])
            .unwrap();
        assert_eq!(
            session
                .values()
                .text(session.properties()[0].value)
                .unwrap(),
            expected
        );
    }
    for (d, text) in [
        (999_999_500_000_000.0, "999999500000000"),
        (1_000_000_500_000_000.0, "1000000500000000"),
        (-1_500_000_500_000_000.0, "-1500000500000000"),
        (12_000_000_500_000_000.0, "12000000500000000"),
        (9_007_199_254_740_992.0, "9007199254740992"),
        (1e18, "1000000000000000000"),
        (1e19, "1e+19"),
        (-1e19, "-1e+19"),
        (1.5, "1.5"),
        (40.0, "40"),
    ] {
        assert_eq!(session.values().text(Value::Double(d)).unwrap(), text);
    }
}

#[test]
fn imports_nested_state_before_open_and_keeps_it_across_turns() {
    let data = bytes(
        "4c4f4f4d0600040001780161016201020203000101080003020200010301000302090101000103000100010000000000070000",
    );
    let mut session = Session::open_with_state(
        decode(&data, DecodeProfile::Bundled).unwrap(),
        Trust::App,
        &[(
            SlotId(0),
            Input::Record(&[
                ("new", Input::List(&[Input::Int(2)])),
                ("a", Input::Text("abc")),
            ]),
        )],
    )
    .unwrap();
    assert_eq!(
        session
            .values()
            .text(session.properties()[0].value)
            .unwrap(),
        "abc"
    );
    session.step(&[Event::Handler("unused", &[])]).unwrap();
    assert_eq!(
        session.values().text(session.state()[0]).unwrap(),
        "{a: abc, new: [2]}"
    );
}

#[test]
fn reordered_rows_keep_each_duplicate_in_order_and_reinsertions_get_new_ids() {
    let data = bytes(
        "4c4f4f4d0400040004726f77730161016200010106030502050305020002010100010200000303000100010100100002270100280101010000000001010200000700",
    );
    let mut session =
        Session::open(decode(&data, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let rows = |s: &Session<'_>| {
        s.instances()
            .iter()
            .filter(|i| i.row_key.is_some())
            .map(|i| i.identity)
            .collect::<Vec<_>>()
    };
    let before = rows(&session);
    session
        .step(&[Event::Set(
            SlotId(0),
            Input::List(&[Input::Text("b"), Input::Text("a"), Input::Text("a")]),
        )])
        .unwrap();
    assert_eq!(rows(&session), [before[1], before[0], before[2]]);
    session
        .step(&[Event::Set(SlotId(0), Input::List(&[]))])
        .unwrap();
    session
        .step(&[Event::Set(SlotId(0), Input::List(&[Input::Text("a")]))])
        .unwrap();
    assert!(!before.contains(&rows(&session)[0]));
}

#[test]
fn changing_a_scalar_slot_keeps_instances_and_ignores_an_equal_write() {
    let data = bytes("4c4f4f4d040002000178000101030d00010201000901010001030001000100000000000700");
    let mut session =
        Session::open(decode(&data, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let storage = session.instances().as_ptr();
    let values = session.properties().as_ptr();
    session
        .step(&[Event::Set(SlotId(0), Input::Int(27))])
        .unwrap();
    assert_eq!(session.instances().as_ptr(), storage);
    assert_eq!(session.properties().as_ptr(), values);
    assert_eq!(
        session
            .values()
            .text(session.properties()[0].value)
            .unwrap(),
        "27"
    );
    let rev = session.revision();
    session
        .step(&[Event::Set(SlotId(0), Input::Int(27))])
        .unwrap();
    assert_eq!(session.revision(), rev);
}

#[test]
fn host_replies_match_arguments_and_source_generations_drop_old_results() {
    use loom_runtime::{
        document::{HostCall, Source},
        host::{Binding, Effect, Kind, Reply},
        model::{ExprId, TableRange},
    };
    let data = bytes(
        "4c4f4f4d0400030001730c746578742e6d65617375726500010105000102010301000d00010901010001030001000100000000000700",
    );
    let bind = Binding {
        name: "text.measure",
        kind: Kind::Pure,
        access: Trust::App,
        min_arguments: 1,
        max_arguments: 1,
        replies: &[
            Reply {
                arguments: &[Input::Text("")],
                value: Input::Int(0),
            },
            Reply {
                arguments: &[Input::Text("ab")],
                value: Input::Int(16),
            },
        ],
    };
    let mut s = Session::open_with_host(
        decode(&data, DecodeProfile::Bundled).unwrap(),
        Trust::App,
        &[],
        &[bind],
    )
    .unwrap();
    s.step(&[Event::Set(SlotId(0), Input::Text("ab"))]).unwrap();
    assert_eq!(s.values().text(s.properties()[0].value).unwrap(), "16");
    assert_eq!(
        s.step(&[Event::Set(SlotId(0), Input::Text("abc"))]),
        Err(Error::MissingReply(0))
    );
    assert_eq!(s.values().text(s.state()[0]).unwrap(), "ab");
    let mut doc = decode(&data, DecodeProfile::Bundled).unwrap();
    doc.program.instructions.truncate(1);
    doc.program.expressions[0].count = 1;
    doc.program.arguments.push(ExprId(0));
    doc.sources.push(Source {
        slot: SlotId(0),
        call: HostCall {
            function: 0,
            arguments: TableRange { start: 0, count: 1 },
        },
    });
    let mut session = Session::open_with_host(
        doc,
        Trust::App,
        &[],
        &[Binding {
            kind: Kind::Source,
            ..bind
        }],
    )
    .unwrap();
    assert!(matches!(
        session.effects(),
        [Effect::Subscribe { generation: 1, .. }]
    ));
    session
        .step(&[Event::Source {
            slot: SlotId(0),
            generation: 1,
            value: Input::Text("new"),
        }])
        .unwrap();
    assert!(matches!(
        session.effects(),
        [Effect::Subscribe { generation: 2, .. }]
    ));
    session
        .step(&[Event::Source {
            slot: SlotId(0),
            generation: 1,
            value: Input::Text("old"),
        }])
        .unwrap();
    assert!(session.effects().is_empty());
    assert_eq!(session.values().text(session.state()[0]).unwrap(), "new");
}
