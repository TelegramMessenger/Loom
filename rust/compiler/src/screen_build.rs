use crate::{Record, Value};
use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Input {
    pub path: String,
    pub size: i64,
    pub hash: String,
}

impl Input {
    pub fn new(path: impl Into<String>, text: Option<&str>) -> Self {
        Self {
            path: path.into(),
            size: text.map_or(-1, |text| text.len() as i64),
            hash: text.map(digest).unwrap_or_default(),
        }
    }
}

pub fn digest(text: &str) -> String {
    let hash =
        text.bytes().fold(0xcbf29ce484222325u64, |hash, byte| (hash ^ u64::from(byte)).wrapping_mul(0x100000001b3));
    format!("{hash:x}")
}

pub fn cache_inputs(inputs: Vec<Input>) -> Vec<Input> {
    if inputs.len() <= 2 {
        return inputs;
    }
    let mut previous = HashMap::new();
    let keep: Vec<_> = inputs.iter().map(|input| previous.insert(&input.path, input) != Some(input)).collect();
    inputs.into_iter().zip(keep).filter_map(|(input, keep)| keep.then_some(input)).collect()
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScreenHeader {
    pub id: String,
    pub requires: Vec<String>,
    pub libraries: Vec<String>,
}

impl ScreenHeader {
    pub fn from_meta(id: impl Into<String>, meta: &Record) -> Self {
        let names = |key| {
            meta.get(key)
                .and_then(Value::as_list)
                .unwrap_or_default()
                .iter()
                .filter_map(Value::as_str)
                .map(str::to_owned)
                .collect()
        };
        Self { id: id.into(), requires: names("requires"), libraries: names("libraries") }
    }

    pub fn manifest(headers: &[Self]) -> Vec<u8> {
        let mut headers: Vec<_> = headers.iter().collect();
        headers.sort_by(|a, b| loom_strings::order(&a.id, &b.id));
        let mut out = String::from("[");
        for (index, header) in headers.into_iter().enumerate() {
            if index != 0 {
                out.push(',');
            }
            out.push_str("{\"id\":");
            crate::json::write_string(&header.id, &mut out);
            for (key, values) in [("libraries", &header.libraries), ("requires", &header.requires)] {
                if values.is_empty() {
                    continue;
                }
                out.push(',');
                crate::json::write_string(key, &mut out);
                out.push_str(":[");
                for (index, value) in values.iter().enumerate() {
                    if index != 0 {
                        out.push(',');
                    }
                    crate::json::write_string(value, &mut out);
                }
                out.push(']');
            }
            out.push('}');
        }
        out.push(']');
        out.into_bytes()
    }
}

#[derive(Debug)]
pub struct CompiledScreen {
    pub binary: Option<Vec<u8>>,
    pub inputs: Vec<Input>,
    pub families: Vec<String>,
    pub header: Option<ScreenHeader>,
}
