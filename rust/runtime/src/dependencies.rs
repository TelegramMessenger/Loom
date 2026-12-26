use crate::model::{PropertyValue, SlotId};

pub(crate) struct Consumer {
    pub instance: u32,
    pub property: usize,
    pub source: PropertyValue,
    pub reads: Vec<SlotId>,
}

#[derive(Default)]
pub(crate) struct Dependencies {
    consumers: Vec<Consumer>,
    rebuild: Vec<bool>,
    by_slot: Vec<Vec<usize>>,
}

impl Dependencies {
    pub(crate) fn len(&self) -> usize {
        self.consumers.len()
    }

    pub(crate) fn truncate(&mut self, count: usize) {
        self.consumers.truncate(count);
        for consumers in &mut self.by_slot {
            consumers.retain(|&consumer| consumer < count);
        }
    }

    pub(crate) fn follow(&mut self, to: impl Fn(u32, usize) -> Option<(u32, usize)>) {
        if self.consumers.is_empty() {
            return;
        }
        let mut prev = 0;
        let mut sorted = true;
        self.consumers.retain_mut(|consumer| {
            let to = to(consumer.instance, consumer.property);
            if let Some((instance, property)) = to {
                if property < prev {
                    sorted = false;
                }
                prev = property;
                consumer.instance = instance;
                consumer.property = property;
                true
            } else {
                false
            }
        });
        if !sorted {
            self.consumers.sort_by_key(|consumer| consumer.property);
        }
        self.by_slot.iter_mut().for_each(Vec::clear);
        for (index, consumer) in self.consumers.iter().enumerate() {
            for slot in &consumer.reads {
                self.by_slot[slot.0 as usize].push(index);
            }
        }
    }

    pub(crate) fn require_rebuild(&mut self, reads: &[SlotId]) {
        for &slot in reads {
            let index = slot.0 as usize;
            if index >= self.rebuild.len() {
                self.rebuild.resize(index + 1, false);
            }
            self.rebuild[index] = true;
        }
    }

    pub(crate) fn rebuilds(&self, slot: SlotId) -> bool {
        self.rebuild.get(slot.0 as usize).copied().unwrap_or(false)
    }

    pub(crate) fn add(
        &mut self,
        instance: u32,
        property: usize,
        source: PropertyValue,
        reads: &mut Vec<SlotId>,
    ) {
        if reads.is_empty() {
            return;
        }
        reads.sort_unstable_by_key(|s| s.0);
        reads.dedup();
        self.insert(instance, property, source, reads);
    }

    fn insert(&mut self, instance: u32, property: usize, source: PropertyValue, reads: &[SlotId]) {
        let index = self.consumers.len();
        for &slot in reads.iter() {
            let slot = slot.0 as usize;
            if self.by_slot.len() <= slot {
                self.by_slot.resize_with(slot + 1, Vec::new);
            }
            self.by_slot[slot].push(index);
        }
        self.consumers.push(Consumer {
            instance,
            property,
            source,
            reads: reads.to_vec(),
        });
    }
    pub(crate) fn affected(&self, slot: SlotId) -> &[usize] {
        self.by_slot
            .get(slot.0 as usize)
            .map(Vec::as_slice)
            .unwrap_or_default()
    }
    pub(crate) fn consumer(&self, id: usize) -> &Consumer {
        &self.consumers[id]
    }
    pub(crate) fn replace(&mut self, id: usize, mut reads: Vec<SlotId>) {
        reads.sort_unstable_by_key(|s| s.0);
        reads.dedup();
        let old = &mut self.consumers[id].reads;
        if *old == reads {
            return;
        }
        for s in old.iter().filter(|s| !reads.contains(s)) {
            self.by_slot[s.0 as usize].retain(|&c| c != id);
        }
        for s in reads.iter().filter(|s| !old.contains(s)) {
            let s = s.0 as usize;
            if self.by_slot.len() <= s {
                self.by_slot.resize_with(s + 1, Vec::new);
            }
            self.by_slot[s].push(id);
        }
        *old = reads;
    }
}
