#![forbid(unsafe_code)]

use loom_compiler::{
    Record, Value,
    screen_build::{Input, ScreenHeader, cache_inputs, digest},
};

#[test]
fn changed_and_missing_inputs_survive_compaction() {
    let a = Input::new("a", Some("a"));
    let b = Input::new("b", Some("é"));
    let absent = Input::new("a", None);
    assert_eq!(a.hash, "af63dc4c8601ec8c");
    assert_eq!(b.size, 2);
    assert_eq!(absent.hash, "");
    assert_eq!(absent.size, -1);
    assert_eq!(digest(""), "cbf29ce484222325");
    assert_eq!(cache_inputs(vec![a.clone(), a.clone()]), [a.clone(), a.clone()]);
    assert_eq!(
        cache_inputs(vec![a.clone(), b.clone(), a.clone(), absent.clone(), a.clone()]),
        [a.clone(), b, absent, a]
    );
}

#[test]
fn manifest_reads_compiled_metadata_and_retains_array_order() {
    let record = Record::from_pairs([
        ("requires".into(), Value::list(vec![Value::string("peer"), Value::Null, Value::string("account")])),
        ("libraries".into(), Value::list(vec![Value::string("a/b")])),
    ]);
    let z = ScreenHeader::from_meta("z", &record);
    let a = ScreenHeader::from_meta("a", &Record::empty());
    assert_eq!(
        ScreenHeader::manifest(&[z, a]),
        br#"[{"id":"a"},{"id":"z","libraries":["a\/b"],"requires":["peer","account"]}]"#
    );
}

#[test]
fn plugin_collects_exact_inputs_and_validates_each_emitted_page() {
    use loom_compiler::command::driver::Profile;
    use std::{cell::Cell, fs};
    let dir = std::env::temp_dir().join(format!("loom-screen-build-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let module = dir.join("local.loom");
    let page = dir.join("home.loom");
    let text = "export func greeting() = \"home\"\n";
    fs::write(&module, text).unwrap();
    fs::write(&page, "import \"./local.loom\"\nText(greeting())\n").unwrap();
    let profile = Profile::load(None, None, None, &[]).unwrap();
    let called = Cell::new(false);
    let output = profile
        .compile_screen(&page, |bytes| {
            called.set(true);
            assert!(!bytes.is_empty());
            Ok(())
        })
        .unwrap();
    assert!(called.get());
    assert_eq!(output.inputs.len(), 2);
    assert_eq!(output.inputs[1].hash, digest(text));
    assert_eq!(output.header.unwrap().id, "home");
    assert!(
        profile
            .compile_screen(&page, |_| Err("document refused".into()))
            .unwrap_err()
            .ends_with(": error: document refused")
    );
    let module = profile.compile_screen(&module, |_| panic!("a module has no binary")).unwrap();
    assert!(module.header.is_none() && module.binary.is_none());
    fs::remove_dir_all(dir).unwrap();
}
