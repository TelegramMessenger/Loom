use super::*;
use crate::document::{Continuation, HostCall};
use std::collections::BTreeMap;

#[derive(Clone)]
struct Await {
    site: Continuation,
    deadline: f64,
    captured: Vec<Value>,
    replies: Vec<Option<Value>>,
    group: bool,
    race: bool,
    exclusive: Option<(ActionId, Option<crate::identity::InstanceId>)>,
}

#[derive(Default)]
pub(super) struct Pending {
    pub now: f64,
    sequence: u64,
    calls: BTreeMap<u64, Await>,
}

impl Pending {
    pub(super) fn transfer(&self, v: Values<'_>, arena: &mut Arena) -> Result<Self> {
        let mut calls = self.calls.clone();
        for call in calls.values_mut() {
            for val in &mut call.captured {
                *val = v.transfer(*val, arena, 0)?;
            }
            for val in call.replies.iter_mut().flatten() {
                *val = v.transfer(*val, arena, 0)?;
            }
        }
        Ok(Self {
            now: self.now,
            sequence: self.sequence,
            calls,
        })
    }

    pub(super) fn is_active(&self, key: (ActionId, Option<crate::identity::InstanceId>)) -> bool {
        self.calls.values().any(|c| c.exclusive == Some(key))
    }
}

impl Turn<'_, '_> {
    fn resume(
        &mut self,
        site: &Continuation,
        success: bool,
        value: Value,
        mut locals: Vec<Value>,
        depth: usize,
    ) -> Result<()> {
        let (index, action) = if success {
            (site.result_local, site.resume)
        } else {
            (site.error_local, site.on_error)
        };
        if let Some(action) = action {
            if let Some(index) = index {
                let i = index as usize;
                if locals.len() <= i {
                    locals.resize(i + 1, Value::Null);
                }
                locals[i] = value;
            }
            self.action(action, &mut locals, depth + 1)?;
        }
        Ok(())
    }

    pub(super) fn suspend(
        &mut self,
        branches: &[HostCall],
        group: bool,
        race: bool,
        site: &Continuation,
        locals: &[Value],
        depth: usize,
    ) -> Result<()> {
        let mut calls = Vec::new();
        for branch in branches {
            calls.push((branch.function, self.arguments(branch.arguments, locals)?));
        }
        let timeout = match site.timeout {
            None => Some(60.0),
            Some(expr) => {
                let v = self.eval(expr, locals)?;
                if v == Value::Null {
                    Some(60.0)
                } else {
                    self.values()
                        .double(v)
                        .filter(|n| n.is_finite() && *n > 0.0)
                }
            }
        };
        let mut fail = if timeout.is_none() {
            Some("timeout")
        } else {
            None
        };
        for (f, args) in &calls {
            if fail.is_none() {
                fail = match self.hosts.get(*f, Kind::Async, args.len(), self.trust) {
                    Ok(_) => None,
                    Err(Error::UnboundFunction(_)) => Some("unimplemented"),
                    Err(_) => Some("denied"),
                };
            }
        }
        let max = match self.trust {
            Trust::App => 256,
            Trust::User => 32,
            Trust::Untrusted => 8,
        };
        let pending = &self.state.pending;
        if fail.is_none()
            && pending
                .calls
                .values()
                .map(|a| a.replies.len())
                .sum::<usize>()
                + branches.len()
                > max
        {
            fail = Some("limit");
        }
        if let Some(message) = fail {
            let value = self.state.arena.string(message.into())?;
            return self.resume(site, false, value, locals.to_vec(), depth);
        }
        let pending = &mut self.state.pending;
        let id = pending
            .sequence
            .checked_add(1)
            .ok_or(Error::Limit("await id"))?;
        pending.sequence = id;
        let max_timeout = if self.trust == Trust::App {
            3600.0
        } else {
            60.0
        };
        let deadline = pending.now + timeout.unwrap_or(60.0).min(max_timeout);
        pending.calls.insert(
            id,
            Await {
                site: *site,
                deadline,
                captured: locals.to_vec(),
                replies: vec![None; calls.len()],
                group,
                race,
                exclusive: self.exclusive,
            },
        );
        for (i, (function, args)) in calls.into_iter().enumerate() {
            self.state.effects.push(Effect::Await {
                request: id,
                branch: i as u8,
                function,
                args,
                deadline,
            });
        }
        Ok(())
    }

    pub(super) fn complete(
        &mut self,
        request: u64,
        branch: u8,
        reply: std::result::Result<Input<'_>, Input<'_>>,
    ) -> Result<()> {
        let Some(call) = self.state.pending.calls.get_mut(&request) else {
            return Ok(());
        };
        let Some(slot) = call.replies.get_mut(branch as usize) else {
            return Ok(());
        };
        if slot.is_some() {
            return Ok(());
        }
        let success = reply.is_ok();
        let answer = reply
            .unwrap_or_else(|error| error)
            .value(&self.doc.constants, &mut self.state.arena)?;
        *slot = Some(answer);
        if success && !call.race && call.replies.iter().any(Option::is_none) {
            return Ok(());
        }
        let call = self
            .state
            .pending
            .calls
            .remove(&request)
            .ok_or(Error::InvalidReference)?;
        self.cancel_branches(request, &call);
        let value = if success && call.group && !call.race {
            self.state
                .arena
                .list(&call.replies.iter().flatten().copied().collect::<Vec<_>>())?
        } else {
            answer
        };
        let previous = std::mem::replace(&mut self.exclusive, call.exclusive);
        let result = self.resume(&call.site, success, value, call.captured, 0);
        self.exclusive = previous;
        result
    }

    fn cancel_branches(&mut self, request: u64, call: &Await) {
        for (branch, reply) in call.replies.iter().enumerate() {
            if reply.is_none() {
                self.state.effects.push(Effect::CancelAwait {
                    request,
                    branch: branch as u8,
                });
            }
        }
    }

    pub(super) fn advance(&mut self, time: f64) -> Result<()> {
        if !time.is_finite() || time < self.state.pending.now {
            return Err(Error::InvalidReference);
        }
        loop {
            let due = self
                .state
                .pending
                .calls
                .iter()
                .filter(|(_, c)| c.deadline <= time)
                .min_by(|a, b| a.1.deadline.total_cmp(&b.1.deadline).then(a.0.cmp(b.0)))
                .map(|(&id, c)| (id, c.deadline));
            if let Some((id, when)) = self
                .state
                .timers
                .next()
                .filter(|(_, t)| *t <= time && due.is_none_or(|(_, d)| *t < d))
            {
                self.budget.charge(1)?;
                self.state.pending.now = when;
                self.fire_timer(id)?;
                continue;
            }
            let Some((id, deadline)) = due else {
                break;
            };
            self.budget.charge(1)?;
            self.state.pending.now = deadline;
            let call = self
                .state
                .pending
                .calls
                .remove(&id)
                .ok_or(Error::InvalidReference)?;
            self.cancel_branches(id, &call);
            let error = self.state.arena.string("timeout".into())?;
            let previous = std::mem::replace(&mut self.exclusive, call.exclusive);
            let result = self.resume(&call.site, false, error, call.captured, 0);
            self.exclusive = previous;
            result?;
        }
        self.state.pending.now = time;
        Ok(())
    }
}
