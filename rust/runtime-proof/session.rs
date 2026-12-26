#![forbid(unsafe_code)]

use loom_runtime::{
    binary::DecodeProfile,
    document::{Document, decode},
    model::{SlotId, Trust, Value},
    session::{Event, Input, Session},
    values::Values,
};
use std::{
    env,
    fs::File,
    io::{self, Read},
    path::PathBuf,
    process::ExitCode,
};

type Result<T> = std::result::Result<T, String>;
const LIMIT: usize = 64 << 20;

enum Item<'a> {
    Scalar(Input<'a>),
    List(Vec<usize>),
    Record(Vec<(&'a str, usize)>),
    Spans(usize),
}

struct Node<'a> {
    item: Item<'a>,
    level: usize,
}

struct Reader<'a> {
    bytes: &'a [u8],
    nodes: Vec<Node<'a>>,
}

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Result<&'a [u8]> {
        let (value, rest) = self.bytes.split_at_checked(count).ok_or("short value")?;
        self.bytes = rest;
        Ok(value)
    }

    fn count(&mut self) -> Result<usize> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap()) as usize)
    }

    fn parse(&mut self, depth: usize) -> Result<usize> {
        if depth > 64 || self.nodes.len() >= 2_000_000 {
            return Err("value limit".into());
        }
        let tag = self.take(1)?[0];
        let mut level = 0;
        let item = match tag {
            0 => Item::Scalar(Input::Null),
            1 | 2 => Item::Scalar(Input::Bool(tag == 2)),
            3 => Item::Scalar(Input::Int(i64::from_le_bytes(
                self.take(8)?.try_into().unwrap(),
            ))),
            4 => Item::Scalar(Input::Double(f64::from_le_bytes(
                self.take(8)?.try_into().unwrap(),
            ))),
            5 => {
                let count = self.count()?;
                Item::Scalar(Input::Text(
                    std::str::from_utf8(self.take(count)?).map_err(|_| "bad UTF-8")?,
                ))
            }
            6 | 7 => {
                let count = self.count()?;
                let mut list = Vec::new();
                let mut record = Vec::new();
                for _ in 0..count {
                    let key = if tag == 7 {
                        let id = self.parse(depth + 1)?;
                        Some(self.text(id)?)
                    } else {
                        None
                    };
                    let child = self.parse(depth + 1)?;
                    level = level.max(self.nodes[child].level + 1);
                    if let Some(key) = key {
                        record.push((key, child));
                    } else {
                        list.push(child);
                    }
                }
                if tag == 7 {
                    Item::Record(record)
                } else {
                    Item::List(list)
                }
            }
            8 => Item::Spans(self.parse(depth + 1)?),
            _ => return Err("unknown value tag".into()),
        };
        self.nodes.push(Node { item, level });
        Ok(self.nodes.len() - 1)
    }

    fn text(&self, index: usize) -> Result<&'a str> {
        match self.nodes[index].item {
            Item::Scalar(Input::Text(s)) => Ok(s),
            _ => Err("expected text".into()),
        }
    }

    fn record(&self, index: usize) -> Result<&[(&'a str, usize)]> {
        match &self.nodes[index].item {
            Item::Record(fields) => Ok(fields),
            _ => Err("expected record".into()),
        }
    }
}

fn inputs<T>(
    nodes: &[Node<'_>],
    level: usize,
    previous: &[Input<'_>],
    work: &mut impl FnMut(&[Input<'_>]) -> Result<T>,
) -> Result<T> {
    let mut lists = Vec::new();
    let mut records = Vec::new();
    for node in nodes.iter().filter(|node| node.level == level) {
        match &node.item {
            Item::List(ids) => lists.push(ids.iter().map(|i| previous[*i]).collect::<Vec<_>>()),
            Item::Record(fields) => records.push(
                fields
                    .iter()
                    .map(|(k, i)| (*k, previous[*i]))
                    .collect::<Vec<_>>(),
            ),
            Item::Spans(_) => return Err("unsupported span input".into()),
            _ => {}
        }
    }
    let mut current = previous.to_vec();
    let mut lists = lists.iter();
    let mut records = records.iter();
    for (i, node) in nodes
        .iter()
        .enumerate()
        .filter(|(_, node)| node.level == level)
    {
        current[i] = match node.item {
            Item::Scalar(value) => value,
            Item::List(_) => Input::List(lists.next().unwrap()),
            Item::Record(_) => Input::Record(records.next().unwrap()),
            Item::Spans(_) => unreachable!(),
        };
    }
    if nodes.iter().any(|n| n.level > level) {
        inputs(nodes, level + 1, &current, work)
    } else {
        work(&current)
    }
}

fn matches(reader: &Reader<'_>, id: usize, values: Values<'_>, actual: Value) -> Result<bool> {
    let error = |e| format!("{e:?}");
    Ok(match (&reader.nodes[id].item, actual) {
        (Item::Scalar(Input::Null), Value::Null) => true,
        (Item::Scalar(Input::Bool(a)), Value::Bool(b)) => *a == b,
        (Item::Scalar(Input::Int(a)), Value::Int(b)) => *a == b,
        (Item::Scalar(Input::Double(a)), Value::Double(b)) => a.to_bits() == b.to_bits(),
        (Item::Scalar(Input::Text(a)), Value::String(b)) => {
            *a == values.string(b).map_err(error)?
        }
        (Item::List(ids), Value::List(range)) => {
            let items = values.list(range).map_err(error)?;
            if ids.len() != items.len() {
                return Ok(false);
            }
            for (id, b) in ids.iter().zip(items) {
                if !matches(reader, *id, values, *b)? {
                    return Ok(false);
                }
            }
            true
        }
        (Item::Record(pairs), Value::Record(id)) => {
            let (keys, items) = values.record(id).map_err(error)?;
            if keys.len() != pairs.len() {
                return Ok(false);
            }
            for (key, item) in keys.iter().zip(items) {
                let key = values.string(*key).map_err(error)?;
                let Ok(i) = pairs.binary_search_by_key(&key, |(name, _)| *name) else {
                    return Ok(false);
                };
                if !matches(reader, pairs[i].1, values, *item)? {
                    return Ok(false);
                }
            }
            true
        }
        (Item::Spans(id), Value::Spans(_)) => {
            return Err(format!("unsupported parsed span comparison at value {id}"));
        }
        _ => false,
    })
}

fn slots<'a>(
    doc: &Document<'_>,
    fields: &[(&str, usize)],
    items: &[Input<'a>],
) -> Result<Vec<(SlotId, Input<'a>)>> {
    fields
        .iter()
        .map(|(name, i)| {
            let slot = doc
                .slots
                .iter()
                .position(|s| doc.constants.string(s.name) == Some(*name))
                .ok_or("unknown state slot")?;
            Ok((SlotId(slot as u32), items[*i]))
        })
        .collect()
}

fn step<'a>(session: &mut Option<Session<'a>>, bytes: &'a [u8], frame: &[u8]) -> Result<bool> {
    let mut r = Reader {
        bytes: frame,
        nodes: Vec::new(),
    };
    let op = r.parse(0)?;
    let op = r.text(op)?;
    if op != "open" && session.is_none() {
        return Ok(false);
    }
    let arg = r.parse(0)?;
    let input_count = r.nodes.len();
    let expected = r.parse(0)?;
    if !r.bytes.is_empty() {
        return Err("trailing frame bytes".into());
    }
    inputs(
        &r.nodes[..input_count],
        0,
        &vec![Input::Null; input_count],
        &mut |items| {
            let err = |e| format!("{op}: {e:?}");
            if op == "open" {
                let doc = decode(bytes, DecodeProfile::Bundled).map_err(|e| e.to_string())?;
                let initial = slots(&doc, r.record(arg)?, items)?;
                *session = Some(Session::open_with_state(doc, Trust::App, &initial).map_err(err)?);
            } else {
                let s = session.as_mut().ok_or("missing session")?;
                match op {
                    "advance" => {
                        let Input::Double(seconds) = items[arg] else {
                            return Err("expected clock time".into());
                        };
                        s.step(&[Event::Clock(seconds)]).map_err(err)?;
                    }
                    "set" => {
                        let input = slots(s.document(), r.record(arg)?, items)?;
                        let events = input
                            .into_iter()
                            .map(|(id, val)| Event::Set(id, val))
                            .collect::<Vec<_>>();
                        s.step(&events).map_err(err)?;
                    }
                    "handle" => {
                        let Input::List(args) = items[arg] else {
                            return Err("expected handler arguments".into());
                        };
                        let Some((Input::Text(name), args)) = args.split_first() else {
                            return Err("missing handler name".into());
                        };
                        s.step(&[Event::Handler(name, args)]).map_err(err)?;
                    }
                    "observe" | "idle" => s.step(&[]).map_err(err)?,
                    other => return Err(format!("unsupported event {other}")),
                }
            }
            Ok(())
        },
    )?;
    let s = session.as_ref().unwrap();
    let fields = r.record(expected)?;
    if fields.len() != s.state().len() {
        return Err("state slot count differs".into());
    }
    for (slot, actual) in s.document().slots.iter().zip(s.state()) {
        let name = s.values().string(slot.name).map_err(|e| format!("{e:?}"))?;
        let i = fields
            .binary_search_by_key(&name, |(key, _)| *key)
            .map_err(|_| format!("missing state.{name}"))?;
        if !matches(&r, fields[i].1, s.values(), *actual)? {
            return Err(format!("state.{name} differs"));
        }
    }
    Ok(true)
}

fn run() -> Result<bool> {
    let bundle = PathBuf::from(env::args_os().nth(1).ok_or("expected bundle")?);
    let io = |e: io::Error| e.to_string();
    let mut bytes = Vec::new();
    File::open(bundle.join("page.loomb"))
        .map_err(io)?
        .take((16 << 20) + 1)
        .read_to_end(&mut bytes)
        .map_err(io)?;
    let expected: usize = std::fs::read_to_string(bundle.join("steps"))
        .map_err(io)?
        .trim()
        .parse()
        .map_err(|_| "invalid step count")?;
    let mut stream = io::stdin().lock();
    let mut session = None;
    let (mut total, mut same) = (0, 0);
    let mut frame = Vec::new();
    let mut first = None;
    loop {
        let mut length = [0u8; 4];
        if stream.read(&mut length[..1]).map_err(io)? == 0 {
            break;
        }
        stream.read_exact(&mut length[1..]).map_err(io)?;
        let n = u32::from_le_bytes(length) as usize;
        if n > LIMIT || total >= expected {
            return Err("invalid frame length or count".into());
        }
        frame.resize(n, 0);
        stream.read_exact(&mut frame).map_err(io)?;
        match step(&mut session, &bytes, &frame) {
            Ok(true) => same += 1,
            Ok(false) => {}
            Err(error) => {
                first.get_or_insert_with(|| format!("step {total}, {error}"));
                session = None;
            }
        }
        total += 1;
    }
    println!("{same}/{expected} state steps match");
    if total != expected {
        first.get_or_insert_with(|| {
            format!("step {total}, reference ended before {expected} steps")
        });
    }
    if let Some(error) = first {
        let page = std::fs::read_to_string(bundle.join("name")).map_err(io)?;
        eprintln!("{}: {error}", page.trim_end());
    }
    Ok(expected > 0 && same == expected && total == expected)
}

fn main() -> ExitCode {
    match run() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::FAILURE,
        Err(error) => {
            eprintln!("{error}");
            ExitCode::FAILURE
        }
    }
}
