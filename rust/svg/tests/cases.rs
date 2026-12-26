use loom_svg::{Limits, compile_counting};

const CASES: &str = include_str!("cases.txt");

fn unpacked(text: &str) -> String {
    let mut out = Vec::new();
    let mut bytes = text.bytes();
    let mut repeats: Vec<(usize, usize)> = Vec::new();
    while let Some(byte) = bytes.next() {
        match byte {
            b'\\' => out.push(match bytes.next() {
                Some(b'n') => b'\n',
                Some(b'r') => b'\r',
                Some(b't') => b'\t',
                Some(b'0') => 0,
                Some(b'[') => b'{',
                Some(b']') => b'}',
                _ => b'\\',
            }),
            b'{' => {
                let count = bytes
                    .by_ref()
                    .take_while(|&b| b != b'*')
                    .fold(0, |n, b| n * 10 + usize::from(b - b'0'));
                repeats.push((out.len(), count));
            }
            b'}' => {
                let (from, count) = repeats.pop().unwrap();
                let unit = out[from..].to_vec();
                out.extend(unit.repeat(count - 1));
            }
            other => out.push(other),
        }
    }
    String::from_utf8(out).unwrap()
}

fn fingerprint(bytes: &[u8]) -> String {
    if bytes.len() <= 160 {
        return bytes.iter().map(|b| format!("{b:02x}")).collect();
    }
    let hash = bytes.iter().fold(0xcbf2_9ce4_8422_2325_u64, |h, &b| {
        (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
    });
    format!("#{}:{hash:016x}", bytes.len())
}

fn limits(text: &str) -> Limits {
    let n: Vec<usize> = text.split(',').map(|v| v.parse().unwrap()).collect();
    Limits {
        max_nodes: n[0],
        max_points: n[1],
        max_stops: n[2],
        max_depth: n[3],
        max_gradients: n[4],
        max_clips: n[5],
        max_dash: n[6],
        max_source_bytes: n[7],
        max_use_depth: n[8],
    }
}

#[test]
fn every_picture_of_the_swift_tests_reads_as_swift_read_it() {
    let mut wrong = Vec::new();
    for (line, case) in CASES.lines().enumerate() {
        let fields: Vec<&str> = case.split('\t').collect();
        let source = unpacked(fields[1]);
        let mut steps = 0;
        let (kind, result, warnings) =
            match compile_counting(&source, &limits(fields[0]), &mut steps) {
                Ok(done) => ("ok", fingerprint(&done.vector.encoded()), done.warnings),
                Err(error) => ("error", error.message, Vec::new()),
            };
        let expected: Vec<String> = fields[5..].iter().map(|w| unpacked(w)).collect();
        let result_expected = if kind == "error" {
            unpacked(fields[4])
        } else {
            fields[4].to_string()
        };
        if (kind, steps, &result, &warnings)
            != (
                fields[2],
                fields[3].parse().unwrap(),
                &result_expected,
                &expected,
            )
        {
            wrong.push(format!(
                "line {}: {kind} {steps} {result} {warnings:?}",
                line + 1
            ));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}
