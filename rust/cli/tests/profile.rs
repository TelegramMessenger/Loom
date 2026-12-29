#![forbid(unsafe_code)]

use loom_tools::{json, protocol::Fields};
use std::{
    env, fs,
    path::PathBuf,
    process::{self, Command},
    time::{SystemTime, UNIX_EPOCH},
};

struct Fixture(PathBuf);

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn profile_runs_without_the_runtime_companion() {
    let path = env::temp_dir().join(format!(
        "loom-cli-profile-{}-{}",
        process::id(),
        SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos()
    ));
    fs::create_dir(&path).unwrap();
    let fixture = Fixture(path);
    let executable = fixture.0.join(format!("loomc{}", env::consts::EXE_SUFFIX));
    fs::copy(env!("CARGO_BIN_EXE_loomc"), &executable).unwrap();
    let page = fixture.0.join("profile.loom");
    fs::write(
        &page,
        r#"state count = 0
Text("Count \(count)")"#,
    )
    .unwrap();
    let run = |args: &[&str]| {
        Command::new(&executable)
            .arg("profile")
            .arg(&page)
            .args(args)
            .output()
            .unwrap()
    };
    let output = run(&["--json"]);
    assert!(output.status.success(), "{:?}", output);
    assert!(output.stderr.is_empty(), "{:?}", output);
    let report = json::parse(std::str::from_utf8(&output.stdout).unwrap()).unwrap();
    let slots = report.field("updateSlots").as_list().unwrap();
    assert_eq!(slots.len(), 1);
    assert_eq!(slots[0].as_str(), Some("count"));
    let phases = report.field("phases").as_list().unwrap();
    assert_eq!(
        phases.iter().filter_map(|phase| phase.string("name")).collect::<Vec<_>>(),
        ["open", "update", "scroll"]
    );
    let functions = report.field("functions").as_list().unwrap();
    assert_eq!(
        functions.iter().filter_map(|table| table.string("label")).collect::<Vec<_>>(),
        ["open", "update", "scroll"]
    );
    for (phase, table) in phases.iter().zip(functions) {
        assert_eq!(
            phase.field("evaluations").as_int(),
            table.field("evaluations").as_int()
        );
        assert!(phase.field("milliseconds").as_double().unwrap() >= 0.);
    }
    let rows = functions[0].field("rows").as_list().unwrap();
    assert!(rows.iter().any(|row| row.string("name") == Some("text.text")));
    let plain = run(&["--top", "1"]);
    assert!(plain.status.success(), "{:?}", plain);
    assert!(plain.stderr.is_empty(), "{:?}", plain);
    let plain = std::str::from_utf8(&plain.stdout).unwrap();
    assert!(plain.contains("open:"));
    assert!(plain.contains("update:"));
    assert!(plain.contains("text.text"));
    let invalid = run(&["--json", "--top", "0"]);
    assert_eq!(invalid.status.code(), Some(1), "{:?}", invalid);
    assert!(invalid.stderr.is_empty(), "{:?}", invalid);
    let error = json::parse(std::str::from_utf8(&invalid.stdout).unwrap()).unwrap();
    assert_eq!(error.string("error"), Some("--top takes a positive number"));
}
