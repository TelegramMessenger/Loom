use super::{Item, Reader};
use loom_runtime::{
    environment::{Answer, FactHost, FormatBatch, Query},
    model::Value,
    values::{Error, Result, STATE_BYTES, VALUE_DEPTH, Values},
};
use std::{
    fmt::Write as _,
    io::{BufReader, Read, Write},
    path::PathBuf,
    process::{Child, ChildStdin, ChildStdout, Command, Stdio},
    sync::Mutex,
};

pub(super) const OPCODES: &[u8] = &[
    55, 56, 57, 58, 59, 60, 66, 67, 75, 81, 82, 83, 84, 85, 86, 87, 102, 103, 106,
];
const WIRE_LIMIT: usize = STATE_BYTES * 3;

pub(super) struct LocaleHost {
    program: PathBuf,
    process: Mutex<Option<Process>>,
}

struct Process {
    child: Child,
    input: ChildStdin,
    output: BufReader<ChildStdout>,
}

impl Drop for Process {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl LocaleHost {
    pub(super) fn configured() -> Option<Self> {
        std::env::var_os("LOOM_PROOF_LOCALE_HOST").map(|program| Self {
            program: program.into(),
            process: Mutex::new(None),
        })
    }

    fn start(&self) -> Result<Process> {
        let mut child = Command::new(&self.program)
            .arg("locale")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .map_err(|_| Error::Unsupported("locale host executable"))?;
        let input = child.stdin.take().ok_or(Error::InvalidReference)?;
        let output = BufReader::new(child.stdout.take().ok_or(Error::InvalidReference)?);
        Ok(Process {
            child,
            input,
            output,
        })
    }
}

fn quoted(text: &mut String, prefix: &str, value: &str) {
    text.push('"');
    text.push_str(prefix);
    for ch in value.chars() {
        match ch {
            '"' => text.push_str("\\\""),
            '\\' => text.push_str("\\\\"),
            '\0'..='\x1f' => write!(text, "\\u{:04x}", ch as u32).unwrap(),
            _ => text.push(ch),
        }
    }
    text.push('"');
}

fn encode(values: Values<'_>, value: Value, text: &mut String, depth: usize) -> Result<()> {
    if depth > VALUE_DEPTH || text.len() > WIRE_LIMIT {
        return Err(Error::Limit("locale query"));
    }
    match value {
        Value::Null => text.push_str("null"),
        Value::Int(n) => write!(text, "\"i{n}\"").unwrap(),
        Value::Double(n) => write!(text, "\"d{:x}\"", n.to_bits()).unwrap(),
        Value::Bool(b) => text.push_str(if b { "true" } else { "false" }),
        Value::String(id) => quoted(text, "s", values.string(id)?),
        Value::List(id) => {
            text.push('[');
            for (i, &item) in values.list(id)?.iter().enumerate() {
                if i > 0 {
                    text.push(',');
                }
                encode(values, item, text, depth + 1)?;
            }
            text.push(']');
        }
        Value::Record(id) => {
            text.push('{');
            let (keys, items) = values.record(id)?;
            for (i, (&key, &item)) in keys.iter().zip(items).enumerate() {
                if i > 0 {
                    text.push(',');
                }
                quoted(text, "", values.string(key)?);
                text.push(':');
                encode(values, item, text, depth + 1)?;
            }
            text.push('}');
        }
        Value::Spans(_) => return Err(Error::InvalidReference),
    }
    Ok(())
}

fn import(bytes: &[u8], count: usize) -> Result<FormatBatch> {
    let mut reader = Reader {
        bytes,
        nodes: Vec::new(),
    };
    let root = reader.parse(0).map_err(|_| Error::InvalidReference)?;
    let Item::List(rows) = &reader.nodes[root].item else {
        return Err(Error::InvalidReference);
    };
    if !reader.bytes.is_empty() || rows.len() != count {
        return Err(Error::InvalidReference);
    }
    let mut batch = FormatBatch::default();
    let mut fields = Vec::with_capacity(9);
    for &id in rows {
        let Item::List(row) = &reader.nodes[id].item else {
            return Err(Error::InvalidReference);
        };
        if row.len() > 9 {
            return Err(Error::InvalidReference);
        }
        fields.clear();
        for &field in row {
            let Item::Scalar(input) = reader.nodes[field].item else {
                return Err(Error::InvalidReference);
            };
            fields.push(input);
        }
        batch.push(&fields)?;
    }
    Ok(batch)
}

impl Process {
    fn query(&mut self, request: &[u8], count: usize) -> Result<FormatBatch> {
        let io_error = |_| Error::Unsupported("query: the locale host stopped, build it again from this checkout");
        self.input.write_all(request).map_err(io_error)?;
        let mut size = [0; 4];
        self.output.read_exact(&mut size).map_err(io_error)?;
        let size = u32::from_le_bytes(size) as usize;
        if size > STATE_BYTES {
            return Err(Error::Limit("locale reply"));
        }
        let mut packet = vec![0; size];
        self.output.read_exact(&mut packet).map_err(io_error)?;
        import(&packet, count)
    }
}

impl FactHost for LocaleHost {
    fn resolve(&self, _: Values<'_>, _: &[Query<'_>]) -> Result<Vec<Answer<'_>>> {
        Err(Error::Unsupported("locale query"))
    }

    fn formats(&self, values: Values<'_>, queries: &[Query<'_>]) -> Result<Option<FormatBatch>> {
        let mut request = String::from("[");
        for (i, query) in queries.iter().enumerate() {
            if i > 0 {
                request.push(',');
            }
            write!(&mut request, "[{}", query.opcode).unwrap();
            for &arg in query.arguments {
                request.push(',');
                encode(values, arg, &mut request, 0)?;
            }
            request.push(']');
        }
        request.push_str("]\n");
        if request.len() > WIRE_LIMIT {
            return Err(Error::Limit("locale query"));
        }
        let mut slot = self.process.lock().map_err(|_| Error::InvalidReference)?;
        if slot.is_none() {
            *slot = Some(self.start()?);
        }
        let result = slot
            .as_mut()
            .ok_or(Error::InvalidReference)?
            .query(request.as_bytes(), queries.len());
        if result.is_err() {
            *slot = None;
        }
        result.map(Some)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[cfg(unix)]
    fn a_host_that_stops_without_an_answer_is_named() {
        let host = LocaleHost { program: "/usr/bin/true".into(), process: Mutex::new(None) };
        let mut process = host.start().unwrap();
        let _ = process.child.wait();
        assert!(matches!(process.query(b"[[106]]\n", 1), Err(Error::Unsupported(reason)) if reason.contains("locale host")));
    }

    #[test]
    fn batch_counts_and_scalar_rows_are_checked() {
        let mut bytes = vec![6, 1, 0, 0, 0, 6, 1, 0, 0, 0, 5, 1, 0, 0, 0, b'x'];
        assert!(import(&bytes, 1).is_ok());
        assert!(import(&bytes, 2).is_err());
        bytes.push(0);
        assert!(import(&bytes, 1).is_err());
        assert!(import(&[6, 1, 0, 0, 0, 6, 1, 0, 0, 0, 6, 0, 0, 0, 0], 1).is_err());
    }
}
