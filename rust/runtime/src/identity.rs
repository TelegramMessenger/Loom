use crate::{
    model::{NodeId, Value},
    session::Instance,
    values::{Error, Result, STATE_BYTES, Values},
};
use std::collections::{HashMap, VecDeque};

#[derive(Clone, Copy, Debug, Default, Hash, Eq, PartialEq)]
pub struct InstanceId(pub u64);

#[derive(Hash, Eq, PartialEq)]
struct Address {
    parent: Option<InstanceId>,
    node: NodeId,
    row: Option<Vec<u8>>,
}

fn put(out: &mut Vec<u8>, bytes: &[u8], left: &mut usize) -> Result<()> {
    *left = left
        .checked_sub(bytes.len())
        .ok_or(Error::Limit("row identity bytes"))?;
    out.extend_from_slice(bytes);
    Ok(())
}

fn sized(out: &mut Vec<u8>, bytes: &[u8], left: &mut usize) -> Result<()> {
    let size = u32::try_from(bytes.len()).map_err(|_| Error::Limit("row identity bytes"))?;
    put(out, &size.to_le_bytes(), left)?;
    put(out, bytes, left)
}

fn encode(
    values: Values<'_>,
    value: Value,
    out: &mut Vec<u8>,
    left: &mut usize,
    depth: usize,
) -> Result<()> {
    if depth > 128 {
        return Err(Error::Limit("row identity depth"));
    }
    let tag = match value {
        Value::Null => 0,
        Value::Bool(false) => 1,
        Value::Bool(true) => 2,
        Value::Int(_) => 3,
        Value::Double(_) => 4,
        Value::String(_) => 5,
        Value::List(_) => 6,
        Value::Record(_) => 7,
        Value::Spans(_) => 8,
    };
    put(out, &[tag], left)?;
    match value {
        Value::Int(i) => put(out, &i.to_le_bytes(), left)?,
        Value::Double(d) => {
            if d.is_nan() {
                return Err(Error::Unsupported("NaN row identity"));
            }
            let bits = if d == 0.0 { 0 } else { d.to_bits() };
            put(out, &bits.to_le_bytes(), left)?;
        }
        Value::String(id) => sized(out, values.string(id)?.as_bytes(), left)?,
        Value::List(range) => {
            put(out, &range.count.to_le_bytes(), left)?;
            for &v in values.list(range)? {
                encode(values, v, out, left, depth + 1)?;
            }
        }
        Value::Record(id) => {
            let (keys, items) = values.record(id)?;
            put(out, &(keys.len() as u32).to_le_bytes(), left)?;
            for (&key, &v) in keys.iter().zip(items) {
                sized(out, values.string(key)?.as_bytes(), left)?;
                encode(values, v, out, left, depth + 1)?;
            }
        }
        Value::Spans(_) => return Err(Error::Unsupported("span row identity")),
        _ => (),
    }
    Ok(())
}

fn address(
    instances: &[Instance],
    index: usize,
    values: Values<'_>,
    left: &mut usize,
) -> Result<Address> {
    let i = &instances[index];
    let parent = i.parent.map(|p| instances[p as usize].identity);
    let row = i
        .row_key
        .map(|v| {
            let mut bytes = Vec::new();
            encode(values, v, &mut bytes, left, 0)?;
            Ok(bytes)
        })
        .transpose()?;
    Ok(Address {
        parent,
        node: i.node,
        row,
    })
}

pub(crate) fn assign(
    previous: Option<(&[Instance], Values<'_>)>,
    instances: &mut [Instance],
    values: Values<'_>,
    mut next: u64,
) -> Result<u64> {
    let mut old: HashMap<Address, VecDeque<InstanceId>> = HashMap::new();
    if let Some((prior, previous_values)) = previous {
        let mut left = STATE_BYTES;
        for (index, i) in prior.iter().enumerate() {
            old.entry(address(prior, index, previous_values, &mut left)?)
                .or_default()
                .push_back(i.identity);
        }
    }
    let mut left = STATE_BYTES;
    for index in 0..instances.len() {
        let saved = if old.is_empty() {
            None
        } else {
            old.get_mut(&address(instances, index, values, &mut left)?)
                .and_then(VecDeque::pop_front)
        };
        instances[index].identity = if let Some(id) = saved {
            id
        } else {
            let id = InstanceId(next);
            next = next
                .checked_add(1)
                .ok_or(Error::Limit("instance identities"))?;
            id
        };
    }
    Ok(next)
}
