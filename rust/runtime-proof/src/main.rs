#![forbid(unsafe_code)]

use std::env;
use std::ffi::OsStr;
use std::io::{self, BufRead, BufReader, Read};
use std::path::Path;
use std::process::{Child, ChildStdout, Command, ExitCode, Stdio};

struct Recorder {
    child: Child,
    output: BufReader<ChildStdout>,
}

impl Recorder {
    fn open(program: &OsStr, bundle: &Path) -> io::Result<Self> {
        let mut child = Command::new(program)
            .arg("record")
            .arg(bundle)
            .stdout(Stdio::piped())
            .spawn()?;
        let output = BufReader::new(child.stdout.take().expect("piped stdout"));
        Ok(Self { child, output })
    }

    fn row(&mut self, buffer: &mut Vec<u8>) -> io::Result<()> {
        buffer.clear();
        let limit = 64 * 1024 * 1024;
        (&mut self.output).take(limit).read_until(b'\n', buffer)?;
        if !buffer.is_empty() && !buffer.ends_with(b"\n") {
            return Err(io::Error::other("unterminated or oversized transcript row"));
        }
        Ok(())
    }
}

impl Drop for Recorder {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn location(row: &[u8]) -> String {
    let mut fields = row.split(|&byte| byte == b'\t');
    let mut next = || String::from_utf8_lossy(fields.next().unwrap_or(b"<EOF>"));
    format!("step {}, element {}, property {}", next(), next(), next())
}

fn compare(reference: &OsStr, candidate: &OsStr, bundle: &Path) -> io::Result<()> {
    let expected: usize = std::fs::read_to_string(bundle.join("steps"))?
        .trim()
        .parse()
        .map_err(|_| io::Error::other("invalid expected step count"))?;
    let mut left = Recorder::open(reference, bundle)?;
    let mut right = Recorder::open(candidate, bundle)?;
    let (mut a, mut b) = (Vec::new(), Vec::new());
    let mut steps: usize = 0;
    let mut complete = false;
    loop {
        left.row(&mut a)?;
        right.row(&mut b)?;
        if a != b {
            return Err(io::Error::other(format!(
                "{} differs (candidate {})",
                location(&a),
                location(&b)
            )));
        }
        if a.is_empty() {
            break;
        }
        let line = a.strip_suffix(b"\n").unwrap();
        let mut fields = line.splitn(4, |&byte| byte == b'\t');
        let index = std::str::from_utf8(fields.next().unwrap_or_default())
            .ok()
            .and_then(|text| text.parse::<usize>().ok());
        let path = fields.next();
        let property = fields.next();
        let data = fields.next();
        if path == Some(b"-") && property == Some(b"step") {
            steps += 1;
        }
        if index != steps.checked_sub(1) || data.is_none() {
            return Err(io::Error::other(format!("invalid row at {}", location(&a))));
        }
        complete = path == Some(b"-") && property == Some(b"complete") && data == Some(b"t");
    }
    let left_status = left.child.wait()?;
    let right_status = right.child.wait()?;
    if !left_status.success() || !right_status.success() || steps != expected || !complete {
        return Err(io::Error::other(format!(
            "{steps}/{expected} steps, completed {complete}, reference {left_status}, candidate {right_status}"
        )));
    }
    Ok(())
}

fn main() -> ExitCode {
    let args: Vec<_> = env::args_os().skip(1).collect();
    if args.len() < 3 {
        eprintln!("usage: loom-runtime-proof REFERENCE CANDIDATE BUNDLE...");
        return ExitCode::FAILURE;
    }
    let mut same = 0;
    for bundle in &args[2..] {
        let bundle = Path::new(bundle);
        match compare(&args[0], &args[1], bundle) {
            Ok(()) => same += 1,
            Err(error) => {
                let page = std::fs::read_to_string(bundle.join("name"))
                    .unwrap_or_else(|_| bundle.display().to_string());
                eprintln!("{}: {error}", page.trim_end());
            }
        }
    }
    println!("{same} of {} pages the same", args.len() - 2);
    ExitCode::from(u8::from(same != args.len() - 2))
}
