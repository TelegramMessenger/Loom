use gpui::{EffectContents, EffectImage, EffectTexture};
use std::{collections::HashMap, rc::Rc};

pub const MAX_ENTRIES: usize = 128;
pub const MAX_COST: u64 = 256 << 20;

pub struct Fresh {
    pub id: u64,
    pub definition: Box<[u8]>,
    pub dependencies: Vec<Rc<EffectImage>>,
    pub dependency_slots: Vec<usize>,
    pub texture_bytes: u64,
    pub step_count: usize,
    pub cost: u64,
    pub image: Rc<EffectImage>,
}

pub struct CachedSteps {
    pub image: Rc<EffectImage>,
    pub definition_len: usize,
    pub texture_bytes: u64,
    pub step_count: usize,
}

struct Kept {
    fresh: Fresh,
    used: u64,
}

#[derive(Default)]
pub struct Cache {
    entries: HashMap<u64, Kept>,
    cost: u64,
    tick: u64,
    decoded: Vec<Rc<EffectImage>>,
    ids: Vec<u64>,
    fresh: Vec<Fresh>,
}

impl Cache {
    pub fn find_pixels(
        &self,
        id: u64,
        texture: EffectTexture,
        pixels: &[u8],
        padding: &[u8],
    ) -> Option<Rc<EffectImage>> {
        let kept = &self.entries.get(&id)?.fresh;
        let EffectContents::Pixels(bytes) = &kept.image.contents else {
            return None;
        };
        (kept.image.texture == texture && *kept.definition == *padding && bytes == pixels)
            .then(|| kept.image.clone())
    }

    pub fn find_cached_steps(
        &self,
        id: u64,
        remaining: &[u8],
        decoded: &[Rc<EffectImage>],
    ) -> Option<CachedSteps> {
        let kept = &self.entries.get(&id)?.fresh;
        if !matches!(kept.image.contents, EffectContents::Steps { .. }) {
            return None;
        }
        if !remaining.starts_with(&kept.definition) {
            return None;
        }
        let same_deps = kept
            .dependency_slots
            .iter()
            .zip(&kept.dependencies)
            .all(|(&slot, expected)| {
                decoded
                    .get(slot)
                    .is_some_and(|actual| Rc::ptr_eq(actual, expected))
            });
        same_deps.then(|| CachedSteps {
            image: kept.image.clone(),
            definition_len: kept.definition.len(),
            texture_bytes: kept.texture_bytes,
            step_count: kept.step_count,
        })
    }

    pub fn take_scratch(&mut self) -> (Vec<Rc<EffectImage>>, Vec<u64>, Vec<Fresh>) {
        (
            std::mem::take(&mut self.decoded),
            std::mem::take(&mut self.ids),
            std::mem::take(&mut self.fresh),
        )
    }

    pub fn restore_scratch(
        &mut self,
        mut decoded: Vec<Rc<EffectImage>>,
        mut ids: Vec<u64>,
        mut fresh: Vec<Fresh>,
        max_len: usize,
    ) {
        decoded.clear();
        if decoded.capacity() > max_len {
            decoded.shrink_to(max_len);
        }
        ids.clear();
        if ids.capacity() > max_len {
            ids.shrink_to(max_len);
        }
        fresh.clear();
        if fresh.capacity() > max_len {
            fresh.shrink_to(max_len);
        }
        self.decoded = decoded;
        self.ids = ids;
        self.fresh = fresh;
    }

    pub fn commit(&mut self, used: &[u64], fresh: &mut Vec<Fresh>) {
        self.tick += 1;
        for entry in fresh.drain(..) {
            self.remove(entry.id);
            if entry.cost <= MAX_COST {
                self.cost += entry.cost;
                self.entries.insert(
                    entry.id,
                    Kept {
                        fresh: entry,
                        used: self.tick,
                    },
                );
            }
        }
        for id in used {
            if let Some(kept) = self.entries.get_mut(id) {
                kept.used = self.tick;
            }
        }
        while self.entries.len() > MAX_ENTRIES || self.cost > MAX_COST {
            let Some(oldest) = self
                .entries
                .iter()
                .min_by_key(|(_, kept)| kept.used)
                .map(|(id, _)| *id)
            else {
                break;
            };
            self.remove(oldest);
        }
    }

    fn remove(&mut self, id: u64) {
        if let Some(kept) = self.entries.remove(&id) {
            self.cost -= kept.fresh.cost;
        }
    }

    #[cfg(test)]
    pub fn scratch_capacities(&self) -> (usize, usize, usize) {
        (
            self.decoded.capacity(),
            self.ids.capacity(),
            self.fresh.capacity(),
        )
    }

    #[cfg(test)]
    pub fn definition_bytes(&self, id: u64) -> usize {
        self.entries[&id].fresh.definition.len()
    }

    #[cfg(test)]
    pub fn totals(&self) -> (usize, u64) {
        (self.entries.len(), self.cost)
    }
}
