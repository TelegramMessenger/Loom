use super::{Error, Snapshot, Value};
use loom_render::runtime::Display;

fn inherit(flags: &mut [u8], parent: impl Fn(usize) -> Option<u32>) -> Result<(), Error> {
    let mut path = Vec::new();
    for i in 0..flags.len() {
        let mut index = i;
        let result = loop {
            match flags.get(index) {
                Some(0) => {
                    flags[index] = 1;
                    path.push(index);
                    let Some(next) = parent(index) else {
                        break 2;
                    };
                    index = next as usize;
                }
                Some(&known @ (2 | 3)) => break known,
                _ => return Err(Error::Index),
            }
        };
        for index in path.drain(..) {
            flags[index] = result;
        }
    }
    Ok(())
}

pub(super) fn filtered(
    s: &Snapshot<'_, '_>,
    empty_secret_host: bool,
) -> Result<Option<Display>, Error> {
    if !s.display.is_complete() {
        return Err(Error::Limit);
    }
    let mut hidden = Vec::new();
    let instances = s.session.instances();
    let values = s.session.values();
    for (index, item) in instances.iter().enumerate() {
        let props = item
            .properties
            .slice(s.session.properties())
            .ok_or(Error::Index)?;
        let mut protected = false;
        for p in props.iter().filter(|p| p.action.is_none()) {
            let active = match (p.key, p.value) {
                (164, value) => values.truth(value).map_err(|_| Error::Index)?,
                (241 | 244, Value::String(id)) => {
                    !values.string(id).map_err(|_| Error::Index)?.is_empty()
                }
                (241 | 244, Value::Null) => false,
                (241 | 244, _) => true,
                _ => false,
            };
            if active && !(empty_secret_host && loom_render::runtime::empty_host_slot(item.kind, p))
            {
                protected = true;
                break;
            }
        }
        if protected {
            if hidden.is_empty() {
                hidden.resize(instances.len(), 0);
            }
            hidden[index] = 3;
        }
    }
    if hidden.is_empty() {
        return Ok(None);
    }
    inherit(&mut hidden, |index| instances[index].parent)?;
    let mut visible = Display::default();
    let mut removed = false;
    for (i, layer) in s.display.layers.iter().enumerate() {
        if *hidden.get(layer.instance as usize).ok_or(Error::Index)? == 3 {
            removed = true;
            continue;
        }
        let end = s
            .display
            .layers
            .get(i + 1)
            .map_or(s.display.ops.len(), |next| next.ops as usize);
        let ops = s
            .display
            .ops
            .get(layer.ops as usize..end)
            .ok_or(Error::Index)?;
        let mut public = *layer;
        public.ops = visible.ops.len().try_into().map_err(|_| Error::Limit)?;
        visible.layers.push(public);
        visible.ops.extend_from_slice(ops);
    }
    if !removed && s.display.drawing().is_none() && s.display.flight_groups().is_empty() {
        return Ok(None);
    }
    Ok(Some(visible))
}

pub(super) fn snapshot<'a, 'd>(
    s: &Snapshot<'a, 'd>,
    filtered: Option<&'a Display>,
) -> Snapshot<'a, 'd> {
    Snapshot {
        display: filtered.unwrap_or(s.display),
        ..*s
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn descendants_follow_protection_across_reordered_subtrees() {
        let mut flags = [0, 0, 0, 3, 0, 0];
        let parents = [None, Some(4), Some(0), Some(0), Some(3), Some(2)];
        inherit(&mut flags, |i| parents[i]).unwrap();
        assert_eq!(flags, [2, 3, 2, 3, 3, 2]);
        assert_eq!(
            inherit(&mut [0, 0], |i| Some(1 - i as u32)),
            Err(Error::Index)
        );
    }
}
