use super::{Arc, Effects, Mixing};

#[derive(Default)]
pub(crate) struct EffectTable {
    elements: Vec<Option<Arc<Effects>>>,
    active: usize,
    cuts: usize,
}

fn cuts(effects: &Effects) -> bool {
    matches!(
        effects.mixing,
        Some(Mixing::Copy | Mixing::SourceOut | Mixing::DestinationOut)
    )
}

impl EffectTable {
    pub(crate) fn get(&self, &element: &u32) -> Option<&Arc<Effects>> {
        self.elements.get(element as usize)?.as_ref()
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.active == 0
    }

    pub(super) fn has_cuts(&self) -> bool {
        self.cuts != 0
    }

    pub(crate) fn insert(&mut self, element: u32, effects: Arc<Effects>) {
        let index = element as usize;
        if index >= self.elements.len() {
            self.elements.resize(index + 1, None);
        }
        self.cuts += usize::from(cuts(&effects));
        if let Some(old) = self.elements[index].replace(effects) {
            self.cuts -= usize::from(cuts(&old));
        } else {
            self.active += 1;
        }
    }

    pub(crate) fn remove(&mut self, &element: &u32) -> Option<Arc<Effects>> {
        let old = self.elements.get_mut(element as usize)?.take()?;
        self.cuts -= usize::from(cuts(&old));
        self.active -= 1;
        Some(old)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reused_elements_track_only_live_cutouts() {
        let mut table = EffectTable::default();
        let effect = |mixing| {
            Arc::new(Effects {
                mixing,
                ..Default::default()
            })
        };
        assert!(table.get(&9).is_none());
        for kind in [Mixing::Copy, Mixing::SourceOut, Mixing::DestinationOut] {
            table.insert(9, effect(Some(kind)));
            assert!(table.has_cuts());
            assert!(table.get(&8).is_none());
            assert_eq!(table.get(&9).unwrap().mixing, Some(kind));
            table.insert(1, effect(Some(kind)));
            table.insert(9, effect(None));
            assert!(table.has_cuts());
            assert!(table.remove(&1).is_some());
            assert!(table.remove(&1).is_none());
            assert!(!table.has_cuts());
            assert!(!table.is_empty());
            table.remove(&9);
            assert!(table.is_empty());
        }
    }
}
