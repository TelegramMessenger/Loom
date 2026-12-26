#![forbid(unsafe_code)]

use loom_compiler::{
    Options, Trust, compile,
    libraries::{Libraries, Library},
};

fn check(source: &str, trust: Trust) -> Result<(), String> {
    let mut libraries = Libraries::standard();
    libraries.declare(
        Library::from_json(
            r#"{"name":"custom","functions":[{"name":"open","access":"user"},{"name":"read","access":"app"}]}"#,
        )
        .unwrap(),
    );
    let options = Options {
        trust,
        prelude: None,
        libraries: &libraries,
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    };
    compile(source, &options).map(|_| ()).map_err(|e| e.to_string())
}

#[test]
fn source_bytes_are_checked_before_lexing() {
    for trust in [Trust::Untrusted, Trust::User] {
        let source = "😀".repeat((1 << 18) + 1);
        assert_eq!(check(&source, trust).unwrap_err(), "1:1: source is larger than 1 MiB");
    }
}

#[test]
fn access_follows_the_manifest() {
    let user = "import custom\nText(custom.open())";
    let app = "import custom\nText(custom.read())";
    assert!(
        check(user, Trust::Untrusted)
            .unwrap_err()
            .ends_with("custom.open needs user access; this document is untrusted")
    );
    assert!(check(app, Trust::User).unwrap_err().ends_with("custom.read needs app access; this document is user"));
    assert!(check(user, Trust::User).is_ok());
    assert!(check(app, Trust::App).is_ok());
    assert!(Library::from_json(r#"{"name":"custom","functions":[{"name":"read","access":"admin"}]}"#).is_err());
}

#[test]
fn subscription_limit_for_external_documents() {
    let mut source = "import time\n".to_owned();
    for i in 0..32 {
        source += &format!("state t{i} = 0 from time.now()\n");
    }
    assert!(check(&format!("{source}Text(t0)"), Trust::Untrusted).is_ok());
    source += "state last = 0 from time.now()\nText(t0)";
    for trust in [Trust::Untrusted, Trust::User] {
        assert_eq!(check(&source, trust).unwrap_err(), "1:1: too many source subscriptions");
    }
    assert!(check(&source, Trust::App).is_ok());
}

#[test]
fn repeated_constant_folding_uses_one_document_budget() {
    let items = |count| (0..count).map(|n: usize| n.to_string()).collect::<Vec<_>>().join(", ");
    let page = |outer| {
        format!(
            "VStack {{ inline for a in [{}] {{\ninline for b in [{}] {{\nText(str(sum(map(range(9000), x => x * x))))\n}} }} }}",
            items(outer),
            items(256)
        )
    };
    let message = check(&page(8), Trust::App).unwrap_err();
    assert!(message.starts_with("3:"), "{message}");
    assert!(message.ends_with("the document takes more than 10000000 steps to compile"), "{message}");
    check(&page(1), Trust::App).unwrap();
}

#[test]
fn expanding_a_shared_constant_counts_each_use() {
    let lines =
        (0..400).map(|i| format!("Text(\"a\").onTap {{ emit(\"e\", [v, t, {i}]) }}")).collect::<Vec<_>>().join("\n");
    let page = |levels| {
        format!(
            "state t = 1\nVStack {{\nlet v = reduce(range({levels}), 1, (a, x) => [\"a\": a, \"b\": a])\n{lines}\n}}"
        )
    };
    let message = check(&page(15), Trust::App).unwrap_err();
    assert!(message.ends_with("the document takes more than 10000000 steps to compile"), "{message}");
    check(&page(4), Trust::App).unwrap();
}

#[test]
fn pure_return_chains_are_bounded() {
    let page = |count| {
        let chain = (0..count).map(|i| format!("  if x == {i} {{ return {i} }}\n")).collect::<String>();
        format!("func f(x) {{\n{chain}  return 0\n}}\nText(str(f(1)))")
    };
    let diagnostic = check(&page(20_000), Trust::App).unwrap_err();
    assert!(diagnostic.ends_with("more than 1024 chained returns in one function"), "{diagnostic}");
    check(&page(200), Trust::App).unwrap();
}

#[test]
fn view_depth_matches_the_parser_limit() {
    let page = |n| format!("{}Spacer(){}", "VStack { ".repeat(n), " }".repeat(n));
    check(&page(127), Trust::Untrusted).unwrap();
    assert_eq!(check(&page(128), Trust::Untrusted).unwrap_err(), "1:1153: nesting deeper than 128 levels");
}
