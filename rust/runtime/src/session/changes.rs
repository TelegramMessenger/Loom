use super::*;

pub(super) struct Watch {
    pub instance: u32,
    pub property: usize,
    pub action: ActionId,
    pub dependency: Option<SlotId>,
}

type Prior = HashMap<(InstanceId, usize), Value>;

pub(super) fn same_property(
    values: Values<'_>,
    a: &EvaluatedProperty,
    b: &EvaluatedProperty,
    remaining: &mut usize,
) -> bool {
    if a == b {
        return true;
    }
    let (Value::String(x), Value::String(y)) = (a.value, b.value) else {
        return false;
    };
    if a.key != b.key || a.binding != b.binding || a.action != b.action {
        return false;
    }
    let (Ok(x), Ok(y)) = (values.string(x), values.string(y)) else {
        return false;
    };
    if x.len() != y.len() || x.len() > *remaining {
        return false;
    }
    *remaining -= x.len();
    x == y
}

impl FrameState {
    pub(super) fn compare_tree(
        &mut self,
        prior: &mut Self,
        constants: &crate::binary::Constants<'_>,
    ) {
        if self.instances.len() != prior.instances.len()
            || self.properties.len() != prior.properties.len()
        {
            return;
        }
        let values = Values {
            constants,
            arena: &self.arena,
        };
        let mut remaining = crate::values::STRING_BYTES;
        let mut changed = prior.changed.take().unwrap_or_default();
        changed.clear();
        for (index, (current, old)) in self.instances.iter().zip(&prior.instances).enumerate() {
            if current.identity != old.identity
                || current.node != old.node
                || current.kind != old.kind
                || current.parent != old.parent
                || current.row_index != old.row_index
                || current.properties.count != old.properties.count
            {
                return;
            }
            if current.properties.count == 0 {
                continue;
            }
            let (Some(a), Some(b)) = (
                current.properties.slice(&self.properties),
                old.properties.slice(&prior.properties),
            ) else {
                return;
            };
            if !a
                .iter()
                .zip(b)
                .all(|(x, y)| same_property(values, x, y, &mut remaining))
            {
                changed.push(index as u32);
            }
        }
        self.changed = Some(changed);
    }

    fn observed(&self) -> Prior {
        self.watches
            .iter()
            .map(|w| {
                let i = &self.instances[w.instance as usize];
                (
                    (i.identity, w.property - i.properties.start as usize),
                    self.properties[w.property].value,
                )
            })
            .collect()
    }
}

impl Turn<'_, '_> {
    pub(super) fn changes(
        &mut self,
        previous: &FrameState,
        values: Option<Values<'_>>,
    ) -> Result<()> {
        if previous.watches.is_empty() || self.state.watches.is_empty() {
            return Ok(());
        }
        let mut prior = previous.observed();
        for pass in 0..8 {
            let mut batch = Vec::new();
            for watch in &self.state.watches {
                self.budget.charge(1)?;
                let i = &self.state.instances[watch.instance as usize];
                let key = (i.identity, watch.property - i.properties.start as usize);
                let Some(&old) = prior.get(&key) else {
                    continue;
                };
                let old = if pass == 0
                    && let Some(values) = values
                {
                    values.transfer(old, &mut self.state.arena, 0)?
                } else {
                    old
                };
                let new = self.state.properties[watch.property].value;
                if std::mem::discriminant(&old) != std::mem::discriminant(&new)
                    || !self.values().equivalent(old, new)?
                {
                    batch.push((watch.dependency, watch.instance, watch.action, new, old));
                }
            }
            if batch.is_empty() {
                break;
            }
            batch.sort_by_key(|(s, ..)| s.map(|s| s.0));
            for (_, index, action, new, old) in batch {
                let instance = &self.state.instances[index as usize];
                self.target = Some(instance.identity);
                let mut locals = instance
                    .locals
                    .slice(&self.state.locals)
                    .ok_or(Error::InvalidReference)?
                    .to_vec();
                locals.extend_from_slice(&[new, old]);
                self.action(action, &mut locals, 0)?;
            }
            self.target = None;
            if !self.state.subscriptions.is_empty() {
                let subscriptions = std::mem::take(&mut self.state.subscriptions);
                self.sources(None, 0, Some((&subscriptions, None)))?;
            }
            prior = self.state.observed();
            self.ids = Identities::resume(self.ids.next(), &self.state.instances, self.values())?;
            self.prior = None;
            self.windows = self
                .state
                .lists
                .drain()
                .map(|(id, l)| (id, l.window.carried(l.count, l.items)))
                .collect();
            self.state.watches.clear();
            self.state.instances.clear();
            for order in self.state.orders.values_mut() {
                order.seen = false;
            }
            self.state.locals.clear();
            self.state.properties.clear();
            self.state.dependencies = Default::default();
            self.build(self.doc.root, None, &[], 0)?;
        }
        Ok(())
    }
}
