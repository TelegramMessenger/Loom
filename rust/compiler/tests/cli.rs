#![forbid(unsafe_code)]

use std::{fs, process::Command};

#[test]
fn swift_compile_transcript_and_overwrite_guard() {
    let folder = std::env::temp_dir().join(format!("loom-cli-test-{}", std::process::id()));
    fs::create_dir(&folder).unwrap();
    let input = folder.join("one.loom");
    let target = folder.join("one.loomb");
    let source = "state x = \"\"\nText(x).onTap { x = \"done\" }\n";
    fs::write(&input, source).unwrap();
    let command = || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_loomc"));
        cmd.arg(&input);
        cmd
    };
    let result = command().args(["--dump", "-o"]).arg(&target).output().unwrap();
    assert!(result.status.success());
    assert!(result.stderr.is_empty());
    assert_eq!(
        String::from_utf8(result.stdout).unwrap(),
        format!(
            concat!(
                "title: \nstate[0] x = \n",
                r#"expr[0] deps=[0] [LoomCore.Instr.slot(0)]
expr[1] deps=[] [LoomCore.Instr.push(LoomCore.Value.string("done"))]
action[0] [LoomCore.ActionOp.set(slot: 0, expr: 1)]
node[0] text children=[] props=["text=expr(0)", "onTap=action(0)"]
{}: 1 nodes, 2 exprs, 1 actions, 50 bytes
"#
            ),
            input.display()
        )
    );
    assert_eq!(fs::read(&target).unwrap().len(), 50);
    let result = command().arg("-o").arg(&input).output().unwrap();
    assert_eq!(result.status.code(), Some(2));
    assert_eq!(result.stderr, b"the output path would overwrite the input source\n");
    assert_eq!(fs::read_to_string(&input).unwrap(), source);
    fs::write(&input, "component Name() { Text(\"A\") }").unwrap();
    let result = command().arg("--skip-modules").output().unwrap();
    assert!(result.status.success());
    assert_eq!(result.stdout, format!("{}: module\n", input.display()).as_bytes());
    fs::remove_dir_all(&folder).unwrap();
}
