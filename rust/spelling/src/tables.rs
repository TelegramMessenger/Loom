use std::collections::HashMap;

pub(crate) struct Replacement {
    pub(crate) from: Vec<u16>,
    pub(crate) to: Vec<u16>,
    pub(crate) at_start: bool,
    pub(crate) at_end: bool,
}

impl Replacement {
    fn matches(&self, word: &[u16], start: usize) -> bool {
        word[start..].starts_with(&self.from)
            && (!self.at_start || start == 0)
            && (!self.at_end || start + self.from.len() == word.len())
    }
}

#[derive(Default)]
pub(crate) struct Replacements {
    entries: Vec<Replacement>,
    by_first: HashMap<u16, Vec<u32>>,
}

impl Replacements {
    pub(crate) fn len(&self) -> usize {
        self.entries.len()
    }

    pub(crate) fn push(&mut self, entry: Replacement) {
        if !entry.from.is_empty() {
            self.entries.push(entry);
        }
    }

    pub(crate) fn index(&mut self) {
        self.by_first.clear();
        for (index, entry) in self.entries.iter().enumerate() {
            let near = self.by_first.entry(entry.from[0]).or_default();
            near.push(index as u32);
        }
    }

    pub(crate) fn matches(
        &self,
        word: &[u16],
        mut spend: impl FnMut(i64) -> bool,
    ) -> Vec<(&Replacement, usize)> {
        let mut found = Vec::new();
        for (start, letter) in word.iter().enumerate() {
            let Some(near) = self.by_first.get(letter) else {
                continue;
            };
            if !spend(near.len() as i64) {
                break;
            }
            for &index in near {
                if self.entries[index as usize].matches(word, start) {
                    found.push((index, start));
                }
            }
        }
        found.sort_unstable();
        found
            .into_iter()
            .map(|(index, start)| (&self.entries[index as usize], start))
            .collect()
    }
}

#[derive(Default)]
pub(crate) struct Relations {
    groups: Vec<Vec<Vec<u16>>>,
    by_first: HashMap<u16, Vec<(u32, u32)>>,
}

impl Relations {
    pub(crate) fn len(&self) -> usize {
        self.groups.len()
    }

    pub(crate) fn push(&mut self, mut group: Vec<Vec<u16>>) {
        group.retain(|letters| !letters.is_empty());
        if group.is_empty() {
            return;
        }
        for (member, letters) in group.iter().enumerate() {
            let near = self.by_first.entry(letters[0]).or_default();
            near.push((self.groups.len() as u32, member as u32));
        }
        self.groups.push(group);
    }

    pub(crate) fn others<'a>(
        &'a self,
        word: &[u16],
    ) -> impl Iterator<Item = (usize, &'a [u16])> + use<'a> {
        let near = word
            .first()
            .and_then(|letter| self.by_first.get(letter))
            .map_or(&[][..], Vec::as_slice);
        let fitting: Vec<_> = near
            .iter()
            .map(|&(group, member)| {
                let group = &self.groups[group as usize];
                (group, &group[member as usize])
            })
            .filter(|(_, letters)| word.starts_with(letters))
            .collect();
        fitting.into_iter().flat_map(|(group, letters)| {
            group
                .iter()
                .filter(move |other| *other != letters)
                .map(move |other| (letters.len(), other.as_slice()))
        })
    }
}
