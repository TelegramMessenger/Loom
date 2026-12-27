#![forbid(unsafe_code)]
use loom_runtime::{
    binary::DecodeProfile,
    document::decode,
    environment::Environment,
    host::{Binding, Effect, Kind, Reply},
    model::{SlotId, Trust},
    session::{Event, Input, Session},
};

fn data() -> Vec<u8> {
    let hex = "4c4f4f4d04000700057175657279066472616674730873656c6563746564056576656e740874696d652e6e6f77066e6f74696365000301050203050004050001050301010101010001020001010002020103000100010000000106010001010001010700";
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect()
}

fn open(bytes: &[u8]) -> Session<'_> {
    Session::open_with_environment(
        decode(bytes, DecodeProfile::Bundled).unwrap(),
        Trust::App,
        &[],
        &[Binding {
            name: "time.now",
            kind: Kind::Source,
            access: Trust::App,
            min_arguments: 1,
            max_arguments: 1,
            replies: &[
                Reply {
                    arguments: &[Input::Text("drafts")],
                    value: Input::Text("drafts"),
                },
                Reply {
                    arguments: &[Input::Text("published")],
                    value: Input::Text("published"),
                },
            ],
        }],
        Environment::default().with_synchronous_sources(),
    )
    .unwrap()
}

fn value(page: &Session<'_>, slot: usize) -> String {
    page.values().text(page.state()[slot]).unwrap()
}

fn send(generation: u64, text: &str) -> Event<'_> {
    Event::Source {
        slot: SlotId(1),
        generation,
        value: Input::Text(text),
    }
}

fn notice(generation: u64) -> Event<'static> {
    Event::SourceHandler {
        slot: SlotId(1),
        generation,
        name: "notice",
        arguments: &[Input::Text("queued")],
    }
}

#[test]
fn retired_source_cannot_publish_or_send_to_the_document() {
    let bytes = data();
    let mut page = open(&bytes);
    assert_eq!(value(&page, 1), "drafts");
    assert_eq!(page.active_subscriptions(), 1);
    assert!(matches!(
        page.effects(),
        [Effect::Subscribe { generation: 1, .. }]
    ));
    page.step(&[Event::Set(SlotId(0), Input::Text("published"))])
        .unwrap();
    assert_eq!(value(&page, 1), "published");
    assert!(matches!(
        page.effects(),
        [Effect::Subscribe { generation: 2, .. }]
    ));
    page.step(&[send(1, "stale drafts"), notice(1)]).unwrap();
    assert_eq!(value(&page, 1), "published");
    assert_eq!(value(&page, 2), "");
    page.step(&[send(2, "new entry")]).unwrap();
    assert_eq!(page.suspend_sources(), [(SlotId(1), 2)]);
    assert_eq!(page.active_subscriptions(), 0);
    page.step(&[send(2, "stale published")]).unwrap();
    assert_eq!(value(&page, 1), "new entry");
}

#[test]
fn resumed_source_gets_a_new_generation_and_uses_the_latest_arguments() {
    let bytes = data();
    let mut page = open(&bytes);
    assert_eq!(page.suspend_sources(), [(SlotId(1), 1)]);
    assert!(page.effects().is_empty());
    assert!(page.suspend_sources().is_empty());
    page.step(&[Event::Set(SlotId(0), Input::Text("published"))])
        .unwrap();
    assert_eq!(value(&page, 1), "drafts");
    page.activate_sources().unwrap();
    assert_eq!(value(&page, 1), "published");
    assert!(matches!(
        page.effects(),
        [Effect::Subscribe { generation: 2, .. }]
    ));
    page.step(&[send(1, "stale"), notice(1)]).unwrap();
    assert_eq!(value(&page, 1), "published");
    assert_eq!(value(&page, 2), "");
    page.step(&[send(2, "accepted"), notice(2)]).unwrap();
    assert_eq!(value(&page, 1), "accepted");
    assert_eq!(value(&page, 2), "queued");
}

#[test]
fn distinct_sources_targeting_the_same_slot_cannot_revive_a_retired_generation() {
    use loom_runtime::{
        document::{HostCall, Source},
        model::TableRange,
    };
    let bytes = data();
    let mut doc = decode(&bytes, DecodeProfile::Bundled).unwrap();
    doc.sources.push(Source {
        slot: SlotId(1),
        call: HostCall {
            function: 0,
            arguments: TableRange::default(),
        },
    });
    let mut page = Session::open_with_host(
        doc,
        Trust::App,
        &[],
        &[Binding {
            name: "time.now",
            kind: Kind::Source,
            access: Trust::App,
            min_arguments: 0,
            max_arguments: 1,
            replies: &[],
        }],
    )
    .unwrap();
    assert!(matches!(
        page.effects(),
        [
            Effect::Subscribe { generation: 1, .. },
            Effect::Subscribe { generation: 2, .. }
        ]
    ));
    page.step(&[Event::Set(SlotId(0), Input::Text("published"))])
        .unwrap();
    assert!(matches!(
        page.effects(),
        [Effect::Subscribe { generation: 3, .. }]
    ));
    page.step(&[send(2, "current"), send(1, "stale")]).unwrap();
    assert_eq!(value(&page, 1), "current");
    assert_eq!(page.suspend_sources(), [(SlotId(1), 3), (SlotId(1), 2)]);
    page.activate_sources().unwrap();
    assert!(matches!(
        page.effects(),
        [
            Effect::Subscribe { generation: 4, .. },
            Effect::Subscribe { generation: 5, .. }
        ]
    ));
}

#[test]
fn source_host_answers_each_subscription_before_open_or_step_returns() {
    struct Host(std::sync::atomic::AtomicU32);
    impl loom_runtime::host::SourceHost for Host {
        fn initial(&self, name: &str, values: loom_runtime::values::Values<'_>, args: &[loom_runtime::model::Value])
            -> loom_runtime::values::Result<Option<Input<'_>>> {
            let n = self.0.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            assert_eq!(name, "time.now");
            assert_eq!(values.text(args[0])?, if n == 0 { "drafts" } else { "published" });
            Ok(Some(Input::Int(i64::from(n + 1))))
        }
    }
    let bytes = data();
    let host = Host(0.into());
    let mut page = Session::open_with_environment(
        decode(&bytes, DecodeProfile::Bundled).unwrap(), Trust::App, &[],
        &[Binding {name: "time.now", kind: Kind::Source, access: Trust::App, min_arguments: 1, max_arguments: 1, replies: &[]}],
        Environment::default().with_source_host(&host),
    ).unwrap();
    assert_eq!(value(&page, 1), "1");
    page.step(&[Event::Set(SlotId(0), Input::Text("published"))]).unwrap();
    assert_eq!(value(&page, 1), "2");
}
