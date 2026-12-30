//! What to do with a change when its screen has moved on, and which screens changed.

use loom_tools::overrides::{
    Base, OverrideRecord, State, merge,
    policy::{Candidate, Outcome, ReconciliationPolicy, SOURCE_UNAVAILABLE},
    record::sha256_text,
    watcher_policy::look,
};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
};

fn base() -> Base {
    Base {
        flavour: "app".into(),
        build: "1".into(),
        revision: 1,
        abi: "a".into(),
        screen: "s".into(),
    }
}

const OLD: &str = "a\nb\nc";
const TEXT: &str = "A\nb\nc";

fn set(items: &[&str]) -> BTreeSet<String> {
    items.iter().map(|item| item.to_string()).collect()
}

#[test]
fn matching_record_and_changed_source() {
    let now = 1_000.0;
    let mut record = OverrideRecord::new(
        "s",
        Some(base()),
        &sha256_text(OLD),
        &sha256_text(TEXT),
        "edit",
        "",
        now,
        now,
        State::Reapplied,
    );
    let active = ReconciliationPolicy::new(Some(record.clone()), &record.source);
    assert_eq!(active.outcome(&base()), Some(Outcome::Current));
    assert_eq!(active.candidate(TEXT, OLD), Candidate::Apply(TEXT.into()));
    let mut changed = base();
    changed.build = "2".into();
    assert_eq!(active.outcome(&changed), None);
    record.state = State::Failed;
    record.reason = "failed".into();
    assert_eq!(
        ReconciliationPolicy::new(Some(record.clone()), &record.source).outcome(&changed),
        Some(Outcome::Failed("failed".into()))
    );

    let edit = ReconciliationPolicy::new(Some(record), &sha256_text(OLD));
    assert_eq!(edit.outcome(&base()), None);
    let pending = edit
        .pending_record("s", SOURCE_UNAVAILABLE, now)
        .expect("a pending record");
    assert!(pending.base.is_none());
    assert_eq!(pending.request, "edit");
    assert_eq!(pending.source, edit.hash);
    assert_eq!(pending.state, State::Pending);
    assert!(
        ReconciliationPolicy::new(Some(pending), &edit.hash)
            .pending_record("s", SOURCE_UNAVAILABLE, now)
            .is_none()
    );
}

#[test]
fn merge_requires_verified_base() {
    let diff = merge::unified_diff(OLD, TEXT, "s.loom", 3).expect("a diff");
    let mut record = OverrideRecord::new(
        "s",
        Some(base()),
        &sha256_text(OLD),
        &sha256_text(TEXT),
        "",
        &diff,
        1.0,
        1.0,
        State::Pending,
    );
    let policy = ReconciliationPolicy::new(Some(record.clone()), &record.source);
    assert_eq!(
        policy.candidate(TEXT, "a\nb\nC"),
        Candidate::Apply("A\nb\nC".into())
    );
    assert_eq!(
        policy.candidate(TEXT, "X\nb\nc"),
        Candidate::Pending("the change conflicts with 1 part of the new screen".into())
    );
    record.base_source = sha256_text("other");
    let mismatch = ReconciliationPolicy::new(Some(record.clone()), &record.source);
    assert_eq!(
        mismatch.candidate(TEXT, OLD),
        Candidate::Pending("the change's base is unknown, so it can't be merged".into())
    );
}

#[test]
fn a_look_at_the_folder_names_the_screens_that_changed() {
    let folder = std::env::temp_dir().join(format!("look-{}", std::process::id()));
    let _ = fs::remove_dir_all(&folder);
    fs::create_dir_all(&folder).unwrap();
    let write = |name: &str, text: &str| fs::write(folder.join(name), text).unwrap();
    write("screen.loom", "one");
    write("screen.default.loom", "template");
    write("notes.txt", "one");
    let (seen, changed) = look(&folder, &BTreeMap::new());
    assert_eq!(changed, set(&["screen"]));
    assert_eq!(seen.keys().collect::<Vec<_>>(), ["screen.loom"]);
    assert!(look(&folder, &seen).1.is_empty());
    write("screen.loom", "two");
    let (seen, changed) = look(&folder, &seen);
    assert_eq!(changed, set(&["screen"]));
    write("screen.loom.record.sig", "signature");
    let (seen, changed) = look(&folder, &seen);
    assert_eq!(changed, set(&["screen"]));
    fs::remove_file(folder.join("screen.loom")).unwrap();
    write("components.loom", "one");
    assert_eq!(look(&folder, &seen).1, set(&["screen", "components"]));
    fs::remove_dir_all(&folder).unwrap();
    assert_eq!(look(&folder, &seen).1, set(&["screen"]));
}
