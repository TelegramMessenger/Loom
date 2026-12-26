use crate::model::{PropertyValue, SlotId};

pub(crate) struct Consumer {
    pub property: usize,
    pub source: PropertyValue,
    pub reads: Vec<SlotId>,
}

#[derive(Default)]
pub(crate) struct Dependencies {
    consumers: Vec<Consumer>,
    by_slot: Vec<Vec<usize>>,
}

impl Dependencies {
    pub(crate) fn add(&mut self, property: usize, source: PropertyValue, reads: &mut Vec<SlotId>) {
        if reads.is_empty() {
            return;
        }
        reads.sort_unstable_by_key(|s| s.0);
        reads.dedup();
        let index = self.consumers.len();
        for &slot in reads.iter() {
            let slot = slot.0 as usize;
            if self.by_slot.len() <= slot {
                self.by_slot.resize_with(slot + 1, Vec::new);
            }
            self.by_slot[slot].push(index);
        }
        self.consumers.push(Consumer {
            property,
            source,
            reads: reads.clone(),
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
