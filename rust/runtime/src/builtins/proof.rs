use super::*;
use std::string::String as Text;

fn parts(body: &str) -> Vec<&str> {
    let mut depth = 0;
    let mut start = 0;
    let mut parts = Vec::new();
    for (i, b) in body.bytes().enumerate() {
        match b {
            b'[' => depth += 1,
            b']' => depth -= 1,
            b',' if depth == 0 => {
                parts.push(&body[start..i]);
                start = i + 1;
            }
            _ => (),
        }
    }
    if start < body.len() {
        parts.push(&body[start..])
    }
    parts
}
fn decode(input: &str, arena: &mut Arena) -> Value {
    let (tag, tail) = input.split_at(1);
    match tag {
        "i" => Int(tail.parse().unwrap()),
        "d" => Double(f64::from_bits(u64::from_str_radix(tail, 16).unwrap())),
        "s" => {
            let bytes = (0..tail.len())
                .step_by(2)
                .map(|i| u8::from_str_radix(&tail[i..i + 2], 16).unwrap())
                .collect();
            arena.string(Text::from_utf8(bytes).unwrap()).unwrap()
        }
        "[" => {
            let text = tail.strip_suffix(']').unwrap();
            let values: Vec<_> = parts(text)
                .into_iter()
                .filter(|s| !s.is_empty())
                .map(|item| decode(item, arena))
                .collect();
            arena.list(&values).unwrap()
        }
        "r" => {
            let body = tail.strip_prefix('[').unwrap().strip_suffix(']').unwrap();
            let fields = parts(body);
            let mut keys = Vec::new();
            let mut values = Vec::new();
            for pair in fields.chunks_exact(2) {
                let String(id) = decode(pair[0], arena) else {
                    panic!()
                };
                keys.push(id);
                values.push(decode(pair[1], arena));
            }
            arena.record(&Constants::default(), &keys, &values).unwrap()
        }
        "t" => Bool(true),
        "f" => Bool(false),
        "n" => Null,
        _ => panic!("invalid input {input}"),
    }
}
fn encode(value: Value, v: Values<'_>) -> Text {
    match value {
        Int(i) => format!("i{i}"),
        Double(d) => format!("d{:x}", d.to_bits()),
        Bool(b) => if b { "t" } else { "f" }.into(),
        Null => "n".into(),
        String(id) => {
            use std::fmt::Write;
            let s = v.string(id).unwrap();
            let mut out = Text::with_capacity(1 + 2 * s.len());
            out.push('s');
            for b in s.bytes() {
                write!(out, "{b:02x}").unwrap()
            }
            out
        }
        List(range) => format!(
            "[{}]",
            v.list(range)
                .unwrap()
                .iter()
                .map(|&x| encode(x, v))
                .collect::<Vec<_>>()
                .join(",")
        ),
        Record(id) => {
            let (keys, items) = v.record(id).unwrap();
            let fields = keys
                .iter()
                .zip(items)
                .flat_map(|(&k, &x)| [encode(String(k), v), encode(x, v)])
                .collect::<Vec<_>>();
            format!("r[{}]", fields.join(","))
        }
        _ => panic!("unsupported result {value:?}"),
    }
}
fn clusters(s: &str) -> Vec<super::graphemes::Cluster> {
    s.split(',')
        .filter(|c| !c.is_empty())
        .map(|c| {
            let mut parts = c.split('.');
            super::graphemes::Cluster {
                end: parts.next().unwrap().parse().unwrap(),
                spelling: parts.next().unwrap().parse().unwrap(),
                whitespace: parts.next().unwrap() == "1",
            }
        })
        .collect()
}
fn compare(corpus: &str) {
    assert!(!corpus.is_empty());
    let constants = Constants::default();
    let mut mismatch = 0;
    for (i, line) in corpus.lines().enumerate() {
        let mut arena = Arena::default();
        let (input, expected) = line.rsplit_once('\t').unwrap();
        let mut fields = input.split('\t');
        let op = fields.next().unwrap().parse().unwrap();
        let args: Vec<_> = fields.map(|arg| decode(arg, &mut arena)).collect();
        let mut facts = expected.split('|');
        let expected = facts.next().unwrap();
        let result = if let Some(source) = facts.next() {
            let part = facts.next().unwrap();
            match call(&constants, &mut arena, op, &args) {
                Err(Error::Unsupported(_)) => super::graphemes::resolve(
                    &constants,
                    &mut arena,
                    op,
                    &args,
                    &clusters(source),
                    &clusters(part),
                ),
                answer => answer,
            }
        } else if op == 201 {
            super::spans::highlight::paint_only(
                Values {
                    constants: &constants,
                    arena: &arena,
                },
                args[0],
                args[1],
            )
            .map(Bool)
        } else if op == 200 {
            let value = super::spans::rich::parse(&constants, &mut arena, args[0]).unwrap();
            let Spans(id) = value else { panic!() };
            let v = Values {
                constants: &constants,
                arena: &arena,
            };
            let p = v.spans(id).unwrap();
            let units = v.string(p.text).unwrap().encode_utf16().count();
            let count = if p.plain {
                usize::from(units != 0)
            } else {
                p.runs.len()
            };
            let [emoji, spoiler, underline] = super::spans::rich::flags(v, value).unwrap();
            let items = super::spans::rich::as_list(&constants, &mut arena, id).unwrap();
            arena.list(&[
                items,
                Bool(emoji),
                Bool(spoiler),
                Bool(underline),
                Int(count as i64),
                Int(units as i64),
            ])
        } else {
            call(&constants, &mut arena, op, &args)
        };
        let actual = match result {
            Ok(value) => encode(
                value,
                Values {
                    constants: &constants,
                    arena: &arena,
                },
            ),
            Err(e) => format!("{e:?}"),
        };
        if actual != expected {
            if mismatch < 20 {
                eprintln!("line {}: {input}: Swift {expected}, Rust {actual}", i + 1)
            }
            mismatch += 1;
        }
    }
    assert_eq!(mismatch, 0);
}
#[test]
fn swift_reference() {
    compare(include_str!("reference.tsv"));
    if let Some(path) = std::env::var_os("LOOM_BUILTIN_CORPUS") {
        compare(&std::fs::read_to_string(path).unwrap())
    }
}

#[test]
fn skin_tone_output_limit() {
    let constants = Constants::default();
    let mut arena = Arena::default();
    let joiners = arena.string("\u{200d}".repeat(64)).unwrap();
    let large = arena.string("a".repeat(STRING_BYTES)).unwrap();
    assert_eq!(
        call(&constants, &mut arena, 100, &[joiners, large]),
        Ok(Null)
    );
    let ab = arena.string("ab".into()).unwrap();
    let over = arena.string("a".repeat(STRING_BYTES - 1)).unwrap();
    assert_eq!(call(&constants, &mut arena, 100, &[ab, over]), Ok(Null));
    let exact = arena.string("a".repeat(STRING_BYTES - 2)).unwrap();
    let String(id) = call(&constants, &mut arena, 100, &[ab, exact]).unwrap() else {
        panic!()
    };
    assert_eq!(
        Values {
            constants: &constants,
            arena: &arena
        }
        .string(id)
        .unwrap()
        .len(),
        STRING_BYTES
    );
}

#[test]
#[ignore = "Release measurement"]
fn expression_benchmark() {
    use crate::document::*;
    use crate::model::*;
    use crate::vm::{Budget, Machine};
    let name = std::env::var("LOOM_BUILTIN_BENCH").unwrap();
    let (op, n, count) = match name.as_str() {
        "bits" => (95, 2, 200000),
        "same" => (45, 3, 10000),
        "changed" => (45, 3, 1000),
        _ => panic!(),
    };
    let mut arena = Arena::default();
    let mut args = if op == 95 {
        vec![Int(0), Int(47)]
    } else {
        vec![
            arena.string("abCd".repeat(1024)).unwrap(),
            arena
                .string(if name == "same" { "xyz" } else { "C" }.into())
                .unwrap(),
            arena.string("xx".into()).unwrap(),
        ]
    };
    let mut program = Program::default();
    program.expressions.push(TableRange {
        start: 0,
        count: u32::from(n) + 1,
    });
    program
        .instructions
        .extend((0..n).map(|i| Instruction::Slot(SlotId(u32::from(i)))));
    program.instructions.push(Instruction::Call(op, n));
    let doc = Document {
        program,
        slots: vec![],
        functions: vec![],
        constants: Constants::default(),
        tree: Default::default(),
        root: NodeId(0),
        title: StringId(0),
        meta: None,
        handlers: vec![],
        sources: vec![],
    };
    let mut stack = Vec::new();
    let mut reads = Vec::new();
    let hosts = crate::host::Hosts::resolve(&doc, &[]).unwrap();
    let mut sum = 0u64;
    let start = std::time::Instant::now();
    for i in 0..count {
        if op == 95 {
            args[0] = Int(i)
        }

        reads.clear();
        let mut budget = Budget::frame();
        let mut machine = Machine {
            document: &doc,
            hosts: &hosts,
            arena: &mut arena,
            trust: Trust::App,
            slots: &args,
            budget: &mut budget,
            reads: &mut reads,
            stack: &mut stack,
        };
        match machine.eval(ExprId(0), &[]).unwrap() {
            Int(i) => sum += i as u64,
            String(id) => {
                sum += Values {
                    constants: &doc.constants,
                    arena: &arena,
                }
                .string(id)
                .unwrap()
                .len() as u64
            }
            v => panic!("unexpected {v:?}"),
        }
    }
    println!("{name} {count} {sum} {}", start.elapsed().as_nanos());
}
