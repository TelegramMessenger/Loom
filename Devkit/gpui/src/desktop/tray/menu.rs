use super::Row;
use safer_ffi::prelude::*;
use std::{
    collections::{HashMap, hash_map::Entry},
    sync::Arc,
};

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomTrayEntry {
    children: usize,
    name_length: usize,
    key_length: usize,
    label_length: usize,
    separator: bool,
    pub(super) checked: bool,
    pub(super) enabled: bool,
}

#[derive(Hash, Eq, PartialEq)]
enum Key {
    Separator(usize),
    Command(i32, Box<str>),
}

#[derive(Default)]
pub(super) struct Identifiers {
    last: i32,
    numbers: HashMap<Key, i32>,
    names: HashMap<i32, Arc<str>>,
}

fn read<'a>(text: &mut &'a [u8], length: usize) -> Option<&'a str> {
    let (value, rest) = text.split_at_checked(length)?;
    *text = rest;
    std::str::from_utf8(value).ok()
}

impl Identifiers {
    pub(super) fn name(&self, id: i32) -> Option<Arc<str>> {
        self.names.get(&id).cloned()
    }

    fn number(&mut self, previous: &Self, key: Key, name: Option<&str>) -> Option<i32> {
        let slot = match self.numbers.entry(key) {
            Entry::Occupied(slot) => return Some(*slot.get()),
            Entry::Vacant(slot) => slot,
        };
        let id = match previous.numbers.get(slot.key()) {
            Some(id) => *id,
            None => {
                self.last = self.last.checked_add(1)?;
                self.last
            }
        };
        slot.insert(id);
        if let Some(name) = name {
            self.names.insert(id, previous.name(id).unwrap_or_else(|| Arc::from(name)));
        }
        Some(id)
    }

    pub(super) fn replace(&mut self, entries: &[LoomTrayEntry], mut text: &[u8]) -> Option<Vec<Row>> {
        let mut next = Self { last: self.last, ..Self::default() };
        let mut rows = Vec::with_capacity(entries.len());
        let mut parents: Vec<(i32, usize)> = Vec::new();
        let mut separators = 0;
        for entry in entries {
            let name = read(&mut text, entry.name_length)?;
            let key = read(&mut text, entry.key_length)?;
            let label = read(&mut text, entry.label_length)?;
            let parent = if let Some((id, left)) = parents.last_mut() {
                let parent = *id;
                *left -= 1;
                if *left == 0 {
                    parents.pop();
                }
                parent
            } else {
                0
            };
            if entry.separator {
                if entry.children != 0 {
                    return None;
                }
                separators += 1;
                let id = next.number(self, Key::Separator(separators), None)?;
                rows.push(Row { id, parent, label: None, checked: false, enabled: true });
            } else {
                let id = next.number(self, Key::Command(parent, key.into()), Some(name))?;
                let label = Some(label.split('\0').next()?.to_owned());
                rows.push(Row { id, parent, label, checked: entry.checked, enabled: entry.enabled });
                if entry.children != 0 {
                    parents.push((id, entry.children));
                }
            }
        }
        if !parents.is_empty() || !text.is_empty() {
            return None;
        }
        *self = next;
        Some(rows)
    }
}

#[cfg(test)]
pub(super) fn batch(items: &[(&str, Option<&str>, usize)]) -> (Vec<LoomTrayEntry>, Vec<u8>) {
    let mut text = Vec::new();
    let mut entries = Vec::new();
    for &(name, label, children) in items {
        let title = label.unwrap_or_default();
        text.extend_from_slice(name.as_bytes());
        text.extend_from_slice(name.as_bytes());
        text.extend_from_slice(title.as_bytes());
        entries.push(LoomTrayEntry {
            children,
            name_length: name.len(),
            key_length: name.len(),
            label_length: title.len(),
            separator: label.is_none(),
            checked: false,
            enabled: true,
        });
    }
    (entries, text)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn publish(ids: &mut Identifiers, items: &[(&str, Option<&str>, usize)]) -> Vec<Row> {
        let (entries, text) = batch(items);
        ids.replace(&entries, &text).unwrap()
    }

    fn picked(ids: &Identifiers, numbers: &[i32]) -> Vec<Arc<str>> {
        numbers.iter().filter_map(|&id| ids.name(id)).collect()
    }

    #[test]
    fn menu_update_prunes_removed_items_and_does_not_reuse_ids() {
        let mut ids = Identifiers::default();
        let old = ("old", Some("Old"), 1);
        let sep = ("sep", None, 0);
        let new = ("new", Some("New"), 0);
        let first = publish(&mut ids, &[old, ("old-child", Some("Old Child"), 0), sep]);
        assert_eq!(first.len(), 3);
        assert_eq!(first[0].label.as_deref(), Some("Old"));
        assert_eq!(first[1].label.as_deref(), Some("Old Child"));
        assert_eq!(first[1].parent, first[0].id);
        assert_eq!(first[2].label, None);
        assert_eq!(picked(&ids, &[first[0].id, first[1].id, first[2].id]), [Arc::from("old"), Arc::from("old-child")]);

        let second = publish(&mut ids, &[new]);
        assert_eq!(second[0].label.as_deref(), Some("New"));
        let kept = second[0].id;
        assert_eq!(picked(&ids, &[first[0].id, first[1].id, first[2].id, kept]), [Arc::from("new")]);

        let third = publish(&mut ids, &[new, ("old", Some("Old"), 0), sep]);
        assert_eq!(third[0].id, kept);
        assert_ne!(third[1].id, first[0].id);
        assert_ne!(third[1].id, kept);
        assert_ne!(third[2].id, first[2].id);
        assert_eq!(picked(&ids, &[first[0].id, third[1].id]), [Arc::from("old")]);
    }

    #[test]
    fn empty_menu_prunes_all_previous_items() {
        let mut ids = Identifiers::default();
        let items = [("first", Some("First"), 0), ("second", Some("Second"), 0)];
        let rows = publish(&mut ids, &items);
        assert_eq!(rows.len(), 2);
        let previous = [rows[0].id, rows[1].id];
        assert_eq!(picked(&ids, &previous), [Arc::from("first"), Arc::from("second")]);
        assert!(publish(&mut ids, &[]).is_empty());
        assert!(picked(&ids, &previous).is_empty());
        assert!(publish(&mut ids, &items).iter().all(|row| !previous.contains(&row.id)));
    }

    #[test]
    fn commands_follow_parents_and_separators_follow_traversal_order() {
        let mut ids = Identifiers::default();
        let a = ("a", Some("A"), 2);
        let b = ("b", Some("B"), 2);
        let item = ("same", Some("Child"), 0);
        let sep = ("sep", None, 0);
        let old = publish(&mut ids, &[a, item, sep, b, ("", None, 0), item]);
        assert_ne!(old[1].id, old[5].id);
        let new = publish(&mut ids, &[b, item, item, a, sep, item, sep]);
        assert_eq!(new[0].id, old[3].id);
        assert_eq!(new[1].id, old[5].id);
        assert_eq!(new[2], new[1]);
        assert_eq!(new[3].id, old[0].id);
        assert_eq!(new[4].id, old[2].id);
        assert_eq!(new[4].parent, new[3].id);
        assert_eq!(new[5].id, old[1].id);
        assert_eq!(new[6].id, old[4].id);
        assert_eq!(new[6].parent, 0);
        assert_eq!(ids.name(new[6].id), None);
        let repeated = [item; super::super::COUNT_LIMIT + 1];
        let rows = publish(&mut ids, &repeated);
        assert_eq!(rows.len(), repeated.len());
        assert!(rows.iter().all(|row| row.id == rows[0].id));
    }

    #[test]
    fn keeps_original_bytes_for_equivalent_keys_until_removal() {
        let mut ids = Identifiers::default();
        let name = "e\u{301}\0x";
        let key = "é\0x";
        let label = "A__B\0C";
        let (mut entries, _) = batch(&[(key, Some(label), 0)]);
        entries[0].name_length = name.len();
        let first = ids.replace(&entries, [name, key, label].concat().as_bytes()).unwrap();
        assert_eq!(first[0].label.as_deref(), Some("A__B"));
        let current = (key, Some("Changed"), 0);
        let next = publish(&mut ids, &[current, ("é", Some("Other"), 0), ("", Some(""), 0)]);
        assert_eq!(first[0].id, next[0].id);
        assert_eq!(ids.name(next[0].id).as_deref(), Some(name));
        assert_eq!(ids.name(next[1].id).as_deref(), Some("é"));
        assert_eq!(ids.name(next[2].id).as_deref(), Some(""));
        assert_eq!(next[2].label.as_deref(), Some(""));
        publish(&mut ids, &[]);
        let readded = publish(&mut ids, &[current]);
        assert_eq!(ids.name(readded[0].id).as_deref(), Some(key));
    }

    #[test]
    fn invalid_publication_cannot_prune_names_or_consume_numbers() {
        let mut ids = Identifiers::default();
        let old = publish(&mut ids, &[("keep", Some("A"), 0)]);
        let (mut entries, mut text) = batch(&[("new", Some("B"), 1), ("child", Some("C"), 0)]);
        assert!(ids.replace(&entries[..1], &text[..7]).is_none());
        assert!(ids.replace(&entries, &text[..text.len() - 1]).is_none());
        text.push(0);
        assert!(ids.replace(&entries, &text).is_none());
        text.pop();
        entries[0].separator = true;
        assert!(ids.replace(&entries, &text).is_none());
        entries[0].separator = false;
        text[7] = 0xff;
        assert!(ids.replace(&entries, &text).is_none());
        assert_eq!(ids.name(old[0].id).as_deref(), Some("keep"));
        assert_eq!(publish(&mut ids, &[("next", Some("D"), 0)])[0].id, old[0].id + 1);
    }
}
