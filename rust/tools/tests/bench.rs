#![forbid(unsafe_code)]
use loom_tools::{json, protocol::Fields, runner::bench::command};
use std::{fs, path::PathBuf};

#[test]
fn bench_times_every_phase_and_names_failures() {
    let root = std::env::temp_dir().join(format!("loom-bench-{}", std::process::id()));
    fs::create_dir_all(&root).unwrap();
    fs::write(
        root.join("list.loom"),
        r#"
state title = "Rows"
ScrollView {
    VStack {
        Text(title)
        for row in [1, 2, 3, 4, 5, 6] key row { Text(str(row)).frame(height: 300) }
    }
}.grow()
"#,
    )
    .unwrap();
    fs::write(
        root.join("list.mock.json"),
        r#"{"scenarios":{"update":{"update":{"title":"More"}},"wrong":{"actions":[{"tap":"absent"}]}}}"#,
    )
    .unwrap();
    fs::write(root.join("broken.loom"), "Text(").unwrap();
    let path = |name: &str| root.join(name).to_str().unwrap().to_owned();
    let output = path("report.json");
    let words = [
        path("list.loom"),
        path("list.loom@update"),
        path("list.loom@wrong"),
        path("broken.loom"),
        "--runs".into(),
        "2".into(),
        "--output".into(),
        output.clone(),
    ];
    let summary = command(&words).unwrap();
    assert!(
        summary.starts_with("2 screens, 2 failed\nbroken: 1:6: "),
        "{summary}"
    );
    assert!(summary.contains("\nlist@wrong: cannot tap #absent"));
    let report = json::parse(&fs::read_to_string(&output).unwrap()).unwrap();
    for (name, updates) in [("list", false), ("list@update", true)] {
        let runs = report.field("screens").field(name).as_list().unwrap();
        assert_eq!(runs.len(), 2);
        for run in runs {
            let time = |key| run.field(key).as_double().unwrap();
            assert!(time("openMs") > 0. && time("openMs") <= time("firstFrameMs"));
            assert!(time("scrollMs") > 0. && time("settleMs") > 0.);
            assert_eq!(time("updateMs") > 0., updates);
            assert!(time("megabytes") >= 0.);
            assert!(time("layers") > 0. && run.field("megaCycles").is_null());
        }
    }
    let refused = [path("list.loom"), "--snapshots".into(), path("shots")];
    assert!(command(&refused).unwrap_err().contains("--snapshots"));
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn bench_opens_folders_and_paths_with_an_at_sign() {
    let root = std::env::temp_dir().join(format!("loom-bench@home-{}", std::process::id()));
    let nested = root.join("cards/more");
    fs::create_dir_all(&nested).unwrap();
    let page = r##"Rect().fill("#dc4242").frame(width: 20, height: 20)"##;
    let screens = [
        root.join("cards/icon@2x.loom"),
        nested.join("row.loom"),
        nested.join("bad.loom"),
    ];
    for screen in &screens {
        fs::write(screen, page).unwrap();
        fs::write(
            screen.with_extension("mock.json"),
            r#"{"scenarios":{"dark":{"theme":"dark"}}}"#,
        )
        .unwrap();
    }
    fs::write(nested.join("bad.mock.json"), "{").unwrap();
    fs::write(nested.join("alone.loom"), page).unwrap();
    fs::create_dir(root.join("empty")).unwrap();
    let bench = |word: String| command(&[word, "--runs".into(), "1".into()]);
    let path = |name: &str| root.join(name).to_str().unwrap().to_owned();
    let folder = bench(path("cards"));
    let single = bench(path("cards/icon@2x.loom"));
    let scenario = bench(path("cards/icon@2x.loom") + "@dark");
    let empty = bench(path("empty"));
    let missing = bench(path("missing.loom"));
    fs::remove_dir_all(&root).unwrap();

    let folder = folder.unwrap();
    assert!(folder.starts_with("2 screens, 1 failed\nbad: "), "{folder}");
    assert_eq!(single.unwrap(), "1 screens, 0 failed");
    assert_eq!(scenario.unwrap(), "1 screens, 0 failed");
    assert!(
        empty
            .unwrap_err()
            .starts_with("no screens with a mock file in ")
    );
    assert_eq!(
        missing.unwrap_err(),
        format!(
            "screen or path not found: {}",
            root.join("missing.loom").display()
        )
    );
}

#[test]
fn bench_refuses_a_fixture_it_cannot_read() {
    let root = std::env::temp_dir().join(format!("loom-bench-fixture-{}", std::process::id()));
    fs::create_dir(&root).unwrap();
    fs::write(
        root.join("page.loom"),
        r#"state title = "Page"
Text(title).id("title")"#,
    )
    .unwrap();
    let fixture = r#"{"actions":[{"expect":"title == \"Mock\""}],"state":{"title":"Mock"}}"#;
    fs::write(root.join("other.mock.json"), fixture).unwrap();
    fs::write(root.join("other.json"), fixture).unwrap();
    let path = |name: &str| root.join(name).to_str().unwrap().to_owned();
    let bench = |fixture: &str| {
        command(&[
            path("page.loom"),
            "--runs".into(),
            "1".into(),
            "--fixture".into(),
            path(fixture),
        ])
    };
    let results = ["other.mock.json", "other.json", "missing.mock.json"].map(bench);
    fs::remove_dir_all(&root).unwrap();
    let [used, wrong, missing] = results;
    assert_eq!(used.unwrap(), "1 screens, 0 failed");
    for refused in [wrong, missing] {
        assert!(refused.unwrap_err().starts_with("mock file not found: "));
    }
}

struct FixtureBench(PathBuf);

impl FixtureBench {
    fn new(name: &str) -> Self {
        let root = std::env::temp_dir().join(format!("loom-bench-{name}-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let bench = Self(root);
        bench.write(
            "page.loom",
            "state title = \"Page\"\nText(title).id(\"title\")",
        );
        bench
    }

    fn write(&self, name: &str, source: &str) {
        fs::write(self.0.join(name), source).unwrap();
    }

    fn run(&self, screens: &[&str], fixture: Option<&str>) -> String {
        let mut words = screens
            .iter()
            .map(|name| self.0.join(name).into_os_string().into_string().unwrap())
            .collect::<Vec<_>>();
        words.extend(["--runs".into(), "1".into()]);
        if let Some(name) = fixture {
            words.extend([
                "--fixture".into(),
                self.0.join(name).into_os_string().into_string().unwrap(),
            ]);
        }
        command(&words).unwrap()
    }
}

impl Drop for FixtureBench {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn bench_uses_the_named_fixture_format_for_every_screen() {
    let bench = FixtureBench::new("named-fixture");
    bench.write(
        "detail.loom",
        "state title = \"Detail\"\nText(title).id(\"title\")",
    );
    bench.write(
        "page.mock.json",
        r#"{"scenarios":{"from-json":{"state":{"title":"JSON"},"actions":[{"expect":"title == \"JSON\""}]}}}"#,
    );
    bench.write(
        "page.mock.loom",
        r#"scenario "from-loom" {
            state(title: "Loom")
            actions([["expect": "title == \"Loom\""]])
        }"#,
    );
    for (fixture, scenario) in [
        ("page.mock.json", "from-json"),
        ("page.mock.loom", "from-loom"),
    ] {
        let first = format!("page.loom@{scenario}");
        let second = format!("detail.loom@{scenario}");
        let report = bench.run(&[&first, &second], Some(fixture));
        assert_eq!(report, "2 screens, 0 failed", "{fixture}");
    }
}

#[test]
fn bench_reports_errors_from_the_selected_fixture_and_keeps_implicit_conflicts() {
    let bench = FixtureBench::new("fixture-diagnostics");
    bench.write(
        "page.mock.loom",
        r#"scenario "default" { state(title: "Loom") }"#,
    );
    bench.write(
        "page.mock.json",
        "{\n  \"state\": {\"title\": \"JSON\"}\n  \"libraries\": {}\n}",
    );

    let selected = bench.run(&["page.loom"], Some("page.mock.loom"));
    assert_eq!(selected, "1 screens, 0 failed");

    let malformed = bench.run(&["page.loom"], Some("page.mock.json"));
    assert!(
        malformed.starts_with("0 screens, 1 failed\npage: "),
        "{malformed}"
    );
    assert!(
        malformed.contains("page.mock.json: line 3 column 3: Invalid JSON"),
        "{malformed}"
    );

    let implicit = bench.run(&["page.loom"], None);
    assert_eq!(
        implicit,
        "0 screens, 1 failed\npage: use one mock file for page.loom"
    );
    fs::remove_file(bench.0.join("page.mock.json")).unwrap();
    assert_eq!(bench.run(&["page.loom"], None), "1 screens, 0 failed");
}
