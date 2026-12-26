use std::mem::take;

use crate::admission::MAX_CONTACTS;
use crate::collision::{LINEAR_SLOP, Manifold, ManifoldPoint, collide};
use crate::distance::distance;
use crate::math::{Transform, V2, cross_sv, dot, max, min};
use crate::pair_map::pair_key;
use crate::physics_world::body_flags::AWAKE;
use crate::physics_world::contact_flags::{EVENTS, LEFT_OUT, SENSOR, TOUCHING};
use crate::support::{ContactView, collide_result};
use crate::types::{Contact, ContactEvent, shape_flags};
use crate::world::{Bodies, StaticContact, World, should_collide};

const MANY_MOVES: usize = 8;

fn match_impulse(p: &mut ManifoldPoint, old: &Manifold) {
    let source = if old.count > 0 && old.p0.id == p.id {
        &old.p0
    } else if old.count > 1 && old.p1.id == p.id {
        &old.p1
    } else {
        return;
    };
    p.normal_impulse = source.normal_impulse;
    p.tangent_impulse = source.tangent_impulse;
}

fn anchor(p: &mut ManifoldPoint, old: &Manifold, center_a: V2, center_b: V2) {
    let point = p.world_point();
    p.anchor_b = point - center_b;
    p.anchor_a = point - center_a;
    match_impulse(p, old);
}

impl Bodies<'_> {
    fn sensor_overlap(&self, c: &Contact, xf_a: Transform, xf_b: Transform) -> bool {
        let (a, b) = (&self.polygons[c.shape_a as usize], &self.polygons[c.shape_b as usize]);
        distance(&a.v.transformed(xf_a), a.count, &b.v.transformed(xf_b), b.count).2 <= a.radius + b.radius
    }

    fn passes_one_way(&self, c: &Contact, xf_a: Transform, xf_b: Transform) -> bool {
        let first = self.shapes[c.shape_a as usize].has(shape_flags::ONE_WAY);
        if c.flags & TOUCHING != 0 || (!first && !self.shapes[c.shape_b as usize].has(shape_flags::ONE_WAY)) {
            return false;
        }
        let (platform, other) = if first { (c.shape_a, c.shape_b) } else { (c.shape_b, c.shape_a) };
        let top = self.shape_aabb(platform, if first { xf_a } else { xf_b }).lower.y;
        self.shape_aabb(other, self.sim_of(other).earlier_transform()).upper.y > top + 2.0 * LINEAR_SLOP
    }

    fn update_contact(&self, c: &mut Contact) -> u8 {
        let (a, b) = (c.body_a as usize, c.body_b as usize);
        if (self.states[a].flags | self.states[b].flags) & AWAKE == 0 {
            return 0;
        }
        if !self.shapes[c.shape_a as usize].fat.overlaps(self.shapes[c.shape_b as usize].fat) {
            return collide_result::PROCESSED | collide_result::DISJOINT;
        }
        let (sa, sb) = (&self.sims[a], &self.sims[b]);
        let (xf_a, xf_b) = (sa.transform(), sb.transform());
        if c.flags & SENSOR != 0 {
            let touching = if self.sensor_overlap(c, xf_a, xf_b) { collide_result::TOUCHING } else { 0 };
            return collide_result::PROCESSED | touching;
        }
        if self.passes_one_way(c, xf_a, xf_b) {
            c.manifold = Manifold::default();
            return collide_result::PROCESSED;
        }
        let mut m =
            collide(&self.polygons[c.shape_a as usize], xf_a, &self.polygons[c.shape_b as usize], xf_b);
        if m.count > 0 {
            anchor(&mut m.p0, &c.manifold, sa.c, sb.c);
            if m.count > 1 {
                anchor(&mut m.p1, &c.manifold, sa.c, sb.c);
            }
        }
        c.manifold = m;
        if m.count == 0 {
            return collide_result::PROCESSED;
        }
        if !sa.is_static() && !sb.is_static() {
            return collide_result::PROCESSED | collide_result::TOUCHING;
        }
        let gap = if m.count > 1 { min(m.p0.separation, m.p1.separation) } else { m.p0.separation };
        let approaching = gap > 0.0 || c.flags & (TOUCHING | LEFT_OUT) != TOUCHING;
        c.flags &= !LEFT_OUT;
        collide_result::PROCESSED
            | collide_result::TOUCHING
            | collide_result::ON_STATIC
            | if approaching { collide_result::APPROACHING } else { 0 }
    }
}

impl World {
    pub(crate) fn update_pairs(&mut self) {
        let moves = take(&mut self.moves);
        let mut found = take(&mut self.found_pairs);
        found.clear();
        let mut stack = take(&mut self.quad_stack);
        let many =
            moves.len() * MANY_MOVES > self.dynamic_tree.leaf_count() && self.quad_tree.build(&self.dynamic_tree);
        for &s in &moves {
            let shape = &self.shapes[s as usize];
            if !shape.has(shape_flags::ALIVE) {
                continue;
            }
            let mut candidate = |t: i32| {
                if t != s
                    && self.pairs.find(pair_key(s, t)) == -1
                    && should_collide(shape, &self.shapes[t as usize], &self.sims, &self.joints)
                    && found.len() < MAX_CONTACTS
                {
                    found.push((s, t));
                }
            };
            if many {
                self.quad_tree.visit(shape.fat, &mut stack, &mut candidate);
            } else {
                self.dynamic_tree.visit(shape.fat, &mut candidate);
            }
            if !shape.in_static_tree && !self.sims[shape.body as usize].is_static() {
                self.static_tree.visit(shape.fat, &mut candidate);
            }
        }
        self.quad_stack = stack;
        for &s in &moves {
            self.shapes[s as usize].flags &= !shape_flags::MOVED;
        }
        for &(s, t) in &found {
            self.create_contact(s, t);
        }
        self.found_pairs = found;
        self.moves = moves;
        self.moves.clear();
    }

    fn create_contact(&mut self, s: i32, t: i32) {
        let key = pair_key(s, t);
        if self.pairs.find(key) != -1 || self.contacts.len() >= MAX_CONTACTS {
            return;
        }
        let circle_first = self.shapes[s as usize].count == 1 && self.shapes[t as usize].count > 1;
        let (shape_a, shape_b) = if circle_first { (t, s) } else { (s, t) };
        let (a, b) = (&self.shapes[shape_a as usize], &self.shapes[shape_b as usize]);
        let either = a.flags | b.flags;
        let sensor = if either & shape_flags::SENSOR != 0 { SENSOR } else { 0 };
        let events = if either & shape_flags::EVENTS != 0 { EVENTS } else { 0 };
        let contact = Contact {
            shape_a,
            shape_b,
            body_a: a.body,
            body_b: b.body,
            flags: sensor | events,
            color: 0,
            friction: (a.friction * b.friction).sqrt(),
            restitution: max(a.restitution, b.restitution),
            rolling_resistance: max(a.rolling_resistance, b.rolling_resistance),
            manifold: Manifold::default(),
        };
        self.pairs.insert(key, self.contacts.len() as i32);
        self.contacts.push(contact);
    }

    pub(crate) fn destroy_contact(&mut self, i: usize) {
        let c = self.contacts[i];
        if c.flags & (TOUCHING | EVENTS) == TOUCHING | EVENTS {
            self.report(&c, false, 0.0);
        }
        self.pairs.remove(pair_key(c.shape_a, c.shape_b));
        self.contacts.swap_remove(i);
        if let Some(moved) = self.contacts.get(i) {
            self.pairs.update(pair_key(moved.shape_a, moved.shape_b), i as i32);
        }
    }

    fn report(&mut self, c: &Contact, begins: bool, speed: f32) {
        let event = ContactEvent {
            shape_a: c.shape_a,
            shape_b: c.shape_b,
            body_a: c.body_a,
            body_b: c.body_b,
            point: self.sims[c.body_a as usize].c + c.manifold.p0.anchor_a,
            speed,
        };
        let list = match (c.flags & SENSOR != 0, begins) {
            (false, true) => &mut self.begin_events,
            (false, false) => &mut self.end_events,
            (true, true) => &mut self.sensor_begin_events,
            (true, false) => &mut self.sensor_end_events,
        };
        list.push(event);
    }

    pub(crate) fn collide(&mut self, dt: f32) {
        self.dynamic_tree.rebuild();
        let mut results = take(&mut self.results);
        let mut contacts = take(&mut self.contacts);
        results.clear();
        results.extend(contacts.iter_mut().map(|c| self.bodies().update_contact(c)));
        self.contacts = contacts;
        self.drop_contacts_behind_others(&mut results, dt);
        self.finish_collide(&results);
        self.results = results;
    }

    fn drop_contacts_behind_others(&mut self, results: &mut [u8], dt: f32) {
        let mut found = take(&mut self.static_contacts);
        found.clear();
        let mut approaching = 0;
        for (i, &result) in results.iter().enumerate() {
            if result & collide_result::ON_STATIC != 0 {
                found.push(StaticContact { contact: i as i32, previous: -1 });
                approaching |= result & collide_result::APPROACHING;
            }
        }
        if approaching != 0 {
            let mut last = take(&mut self.last_static_contact);
            last.resize(self.shapes.len(), -1);
            self.leave_out_covered(results, &mut found, &mut last, dt);
            self.last_static_contact = last;
        }
        self.static_contacts = found;
    }

    fn leave_out_covered(&mut self, results: &mut [u8], found: &mut [StaticContact], last: &mut [i32], dt: f32) {
        let mut contacts = take(&mut self.contacts);
        let view = ContactView { bodies: self.bodies(), contacts: &contacts };
        for (k, link) in found.iter_mut().enumerate() {
            let shape = view.moving_shape(link.contact) as usize;
            link.previous = last[shape];
            last[shape] = k as i32;
        }
        let links = (&*found, &*last);
        for &StaticContact { contact, .. } in links.0 {
            let i = contact as usize;
            if results[i] & collide_result::APPROACHING != 0 && view.is_behind_another(contact, links, results, dt, 0) {
                results[i] |= collide_result::COVERED;
            }
        }
        for &StaticContact { contact, .. } in links.0 {
            let i = contact as usize;
            let view = ContactView { bodies: self.bodies(), contacts: &contacts };
            if results[i] & collide_result::COVERED != 0
                && view.is_behind_another(contact, links, results, dt, collide_result::COVERED)
            {
                contacts[i].flags |= LEFT_OUT;
                contacts[i].manifold.count = 0;
            }
        }
        let view = ContactView { bodies: self.bodies(), contacts: &contacts };
        for link in found {
            last[view.moving_shape(link.contact) as usize] = -1;
        }
        self.contacts = contacts;
    }

    fn finish_collide(&mut self, results: &[u8]) {
        for (i, &result) in results.iter().enumerate().rev() {
            if result & collide_result::PROCESSED == 0 {
                continue;
            }
            if result & collide_result::DISJOINT != 0 {
                self.destroy_contact(i);
                continue;
            }
            let c = &mut self.contacts[i];
            let was_touching = c.flags & TOUCHING != 0;
            let touching = result & collide_result::TOUCHING != 0;
            if touching {
                c.flags |= TOUCHING;
            } else {
                c.flags &= !(TOUCHING | LEFT_OUT);
            }
            if touching == was_touching {
                continue;
            }
            let c = *c;
            if touching {
                self.wake_sleeping(c.body_a);
                self.wake_sleeping(c.body_b);
            }
            if c.flags & EVENTS != 0 {
                let solid = touching && c.flags & (SENSOR | LEFT_OUT) == 0;
                self.report(&c, touching, if solid { self.approach_speed(&c) } else { 0.0 });
            }
        }
    }

    fn wake_sleeping(&mut self, body: i32) {
        if self.states[body as usize].flags & AWAKE == 0 {
            self.wake(body);
        }
    }

    fn approach_speed(&self, c: &Contact) -> f32 {
        let (a, b) = (&self.states[c.body_a as usize], &self.states[c.body_b as usize]);
        let p = &c.manifold.p0;
        let relative = b.v + cross_sv(b.w, p.anchor_b) - a.v - cross_sv(a.w, p.anchor_a);
        -dot(relative, c.manifold.normal)
    }

    pub fn contacts(&self) -> &[Contact] {
        &self.contacts
    }

    pub fn contact_begin_events(&self) -> &[ContactEvent] {
        &self.begin_events
    }

    pub fn contact_end_events(&self) -> &[ContactEvent] {
        &self.end_events
    }

    pub fn sensor_begin_events(&self) -> &[ContactEvent] {
        &self.sensor_begin_events
    }

    pub fn sensor_end_events(&self) -> &[ContactEvent] {
        &self.sensor_end_events
    }

    pub fn contact_impulse(&self, event: &ContactEvent) -> f32 {
        if !self.is_live_shape(event.shape_a) || !self.is_live_shape(event.shape_b) {
            return 0.0;
        }
        let index = self.pairs.find(pair_key(event.shape_a, event.shape_b));
        self.contacts.get(index as usize).map_or(0.0, |c| strongest_push(&c.manifold))
    }

    pub fn visit_contact_impulses(&self, mut visit: impl FnMut(i32, i32, f32)) {
        for c in &self.contacts {
            if c.flags & (TOUCHING | SENSOR) != TOUCHING || !(self.is_awake(c.body_a) || self.is_awake(c.body_b)) {
                continue;
            }
            let impulse = strongest_push(&c.manifold);
            if impulse > 0.0 {
                visit(c.body_a, c.body_b, impulse);
            }
        }
    }

    pub fn solver_stats(&self) -> SolverStats {
        let mut stats = SolverStats { bundles: self.bundles.len(), ..SolverStats::default() };
        for c in &self.contacts {
            if c.flags & (TOUCHING | SENSOR) == TOUCHING {
                stats.touching += 1;
                stats.one_point += usize::from(c.manifold.count == 1);
            }
        }
        stats.bundle_lanes = self.coloring.slots().iter().filter(|&&slot| slot >= 0).count();
        stats
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SolverStats {
    pub touching: usize,
    pub one_point: usize,
    pub bundles: usize,
    pub bundle_lanes: usize,
}

fn strongest_push(m: &Manifold) -> f32 {
    (if m.count > 0 { m.p0.max_normal_impulse } else { 0.0 })
        + if m.count > 1 { m.p1.max_normal_impulse } else { 0.0 }
}
