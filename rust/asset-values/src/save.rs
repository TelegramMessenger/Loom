use crate::record::sorted;
use crate::values::{Value, Values};
use loom_strings::less;

const MOST_NODES: usize = 100_000;
const DEEPEST: usize = 16;
const LONGEST_TEXT: usize = 1 << 20;
const MOST_KEYS: usize = 5000;
const LONGEST_KEY: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Quota,
    Value,
}

pub fn save(values: Values, limit: usize) -> Result<Vec<u8>, Refusal> {
    let mut save = Save { out: Vec::new(), nodes: 0, limit };
    match save.value(values.root(), 0) {
        Some(()) => Ok(save.out),
        None if save.out.len() > limit => Err(Refusal::Quota),
        None => Err(Refusal::Value),
    }
}

pub fn save_blob(entries: &[(&str, &[u8])]) -> Option<Vec<u8>> {
    let is_readable = entries.len() <= MOST_KEYS
        && entries.iter().all(|(key, _)| key.len() <= LONGEST_KEY)
        && entries.is_sorted_by(|a, b| less(a.0, b.0));
    if !is_readable {
        return None;
    }
    let mut save = Save { out: b"LST1".to_vec(), nodes: 0, limit: usize::MAX };
    save.number(entries.len() as u64);
    for (key, value) in entries {
        save.text(key);
        save.out.extend_from_slice(value);
    }
    Some(save.out)
}

struct Save {
    out: Vec<u8>,
    nodes: usize,
    limit: usize,
}

impl Save {
    fn number(&mut self, mut number: u64) {
        while number >= 0x80 {
            self.out.push(number as u8 | 0x80);
            number >>= 7;
        }
        self.out.push(number as u8);
    }

    fn text(&mut self, text: &str) {
        self.number(text.len() as u64);
        self.out.extend_from_slice(text.as_bytes());
    }

    fn fits(&self) -> Option<()> {
        (self.out.len() <= self.limit).then_some(())
    }

    fn value(&mut self, value: Value, depth: usize) -> Option<()> {
        self.nodes += 1;
        if self.nodes > MOST_NODES || depth > DEEPEST {
            return None;
        }
        self.fits()?;
        match value {
            Value::Null => self.out.push(0),
            Value::Bool(flag) => self.out.push(1 + u8::from(flag)),
            Value::Int(number) => {
                self.out.push(3);
                self.number((number << 1 ^ number >> 63) as u64);
            }
            Value::Double(number) => {
                self.out.push(4);
                self.out.extend_from_slice(&number.to_le_bytes());
            }
            Value::String(text) => {
                if text.len() > LONGEST_TEXT {
                    return None;
                }
                self.out.push(5);
                self.text(text);
            }
            Value::List(items) => {
                let items: Vec<_> = items.collect();
                self.out.push(6);
                self.number(items.len() as u64);
                for (_, item) in items {
                    self.value(item, depth + 1)?;
                }
            }
            Value::Record(items) => {
                let mut items: Vec<_> = items.collect();
                if !items.is_sorted_by(|a, b| less(a.0, b.0)) {
                    let members = sorted(items.len(), |place| items[place as usize].0, false);
                    if members.len() < items.len() {
                        return None;
                    }
                    items = members.iter().map(|member| items[member.key as usize].clone()).collect();
                    if !items.is_sorted_by(|a, b| less(a.0, b.0)) {
                        return None;
                    }
                }
                self.out.push(7);
                self.number(items.len() as u64);
                for (key, item) in items {
                    if key.len() > LONGEST_TEXT {
                        return None;
                    }
                    self.text(key);
                    self.value(item, depth + 1)?;
                }
            }
        }
        self.fits()
    }
}
