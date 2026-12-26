use super::page::PageLayout;
use super::tree::{Kind, NIL};
use crate::session::{Rearranged, Session};
use crate::values::{Error, Result};
use std::ops::Range;

pub(super) struct Joined {
    pub fresh: Vec<Range<usize>>,
    lists: Vec<u32>,
}

impl PageLayout {
    pub(super) fn rearranged<'s>(&self, session: &'s Session<'_>) -> Option<&'s Rearranged> {
        let next = !self.is_all_dirty() && self.revision() + 1 == session.revision();
        let known = session.rearranged().filter(|_| next && !self.has_relearned())?;
        (known.before as usize == self.elements.len()).then_some(known)
    }

    pub(super) fn follow(&mut self, session: &Session<'_>, news: &Rearranged) -> Result<Joined> {
        let instances = session.instances();
        let old_len = self.elements.len();
        let new_len = instances.len();
        self.removed.clear();
        let mut from = 0;
        for range in &news.order {
            let (start, end) = (range.start as usize, range.end as usize);
            if start < old_len {
                self.removed.extend_from_slice(&self.elements[from..start]);
                from = end;
            }
        }
        self.removed.extend_from_slice(&self.elements[from..old_len]);

        let mut prefix_ranges = 0;
        let mut prefix_dst = 0usize;
        for range in &news.order {
            let (start, end) = (range.start as usize, range.end as usize);
            if start < old_len && start == prefix_dst {
                prefix_dst += end - start;
                prefix_ranges += 1;
            } else {
                break;
            }
        }

        let mut fresh = Vec::new();
        let tail = &news.order[prefix_ranges..];
        let mut can_shift_left = true;
        let mut scan_dst = prefix_dst;
        let mut left_ranges = 0;
        let mut saw_fresh = false;
        let mut suffix_kept_len = 0usize;
        for range in tail {
            let (start, end) = (range.start as usize, range.end as usize);
            let len = end - start;
            if start < old_len {
                if !saw_fresh {
                    if start >= scan_dst {
                        left_ranges += 1;
                    } else {
                        can_shift_left = false;
                        break;
                    }
                } else {
                    suffix_kept_len += len;
                }
            } else {
                saw_fresh = true;
            }
            scan_dst += len;
        }

        if can_shift_left && left_ranges > 0 && suffix_kept_len * 2 <= new_len - prefix_dst {
            let mut saved_suffix = Vec::with_capacity(suffix_kept_len);
            for range in &tail[left_ranges..] {
                let (start, end) = (range.start as usize, range.end as usize);
                if start < old_len {
                    saved_suffix.extend_from_slice(&self.elements[start..end]);
                }
            }
            if new_len > self.elements.len() {
                self.elements.resize(new_len, NIL);
            }
            let mut dst = prefix_dst;
            for range in &tail[..left_ranges] {
                let (start, end) = (range.start as usize, range.end as usize);
                let len = end - start;
                if start != dst {
                    self.elements.copy_within(start..end, dst);
                    for offset in 0..len {
                        let e = self.elements[dst + offset];
                        self.bound[e as usize].instance = (dst + offset) as u32;
                    }
                }
                dst += len;
            }
            let mut saved_at = 0usize;
            for range in &tail[left_ranges..] {
                let (start, end) = (range.start as usize, range.end as usize);
                let len = end - start;
                if start < old_len {
                    let slice = &saved_suffix[saved_at..saved_at + len];
                    self.elements[dst..dst + len].copy_from_slice(slice);
                    if dst != start {
                        for (offset, &e) in slice.iter().enumerate() {
                            self.bound[e as usize].instance = (dst + offset) as u32;
                        }
                    }
                    saved_at += len;
                } else {
                    let built = dst..dst + len;
                    let new = instances.get(built.clone()).ok_or(Error::InvalidReference)?;
                    for (offset, instance) in new.iter().enumerate() {
                        let e = self.create(instance);
                        self.bound[e as usize].instance = (dst + offset) as u32;
                        self.elements[dst + offset] = e;
                    }
                    fresh.push(built);
                }
                dst += len;
            }
            self.elements.truncate(new_len);
        } else {
            let tail_len = new_len - prefix_dst;
            let mut built_tail = Vec::with_capacity(tail_len);
            let mut dst = prefix_dst;
            for range in tail {
                let (start, end) = (range.start as usize, range.end as usize);
                let len = end - start;
                if start < old_len {
                    built_tail.extend_from_slice(&self.elements[start..end]);
                    if dst != start {
                        for offset in 0..len {
                            let e = self.elements[start + offset];
                            self.bound[e as usize].instance = (dst + offset) as u32;
                        }
                    }
                } else {
                    let built = dst..dst + len;
                    let new = instances.get(built.clone()).ok_or(Error::InvalidReference)?;
                    for (offset, instance) in new.iter().enumerate() {
                        let e = self.create(instance);
                        self.bound[e as usize].instance = (dst + offset) as u32;
                        built_tail.push(e);
                    }
                    fresh.push(built);
                }
                dst += len;
            }
            if new_len > self.elements.len() {
                self.elements.resize(new_len, NIL);
            }
            self.elements[prefix_dst..new_len].copy_from_slice(&built_tail);
            self.elements.truncate(new_len);
        }

        for &e in &self.removed {
            let bound = &mut self.bound[e as usize];
            bound.instance = u32::MAX;
            self.by_identity.remove(&bound.identity);
        }
        let lists = news.lists.iter().filter_map(|&id| self.live(id)).collect();
        Ok(Joined { fresh, lists })
    }

    pub(super) fn join(&mut self, session: &Session<'_>, joined: Joined) -> Result<()> {
        let instances = session.instances();
        let known = self.lists.len();
        let mut fresh = joined.fresh.into_iter().peekable();
        for list in joined.lists {
            let index = self.instance_of(list);
            while let Some(range) = fresh.next_if(|range| range.start < index as usize) {
                self.connect(session, range)?;
            }
            self.children.clear();
            let below = instances.iter().zip(&self.elements).skip(index as usize + 1);
            let below = below.take_while(|(i, _)| i.parent.is_some_and(|p| p >= index));
            let rows = below.filter(|(i, _)| i.parent == Some(index));
            self.children.extend(rows.map(|(_, &e)| e));
            self.adopt_children(list);
            if let Some((count, _)) = session.lazy_rows(self.identity(list)) {
                self.fill_rows(session, index as usize, count as usize)?;
            }
        }
        for range in fresh {
            self.connect(session, range)?;
        }
        let bound = &self.bound;
        let lists = self.lists.len();
        if !self.removed.is_empty() {
            self.lists.retain(|&e| bound[e as usize].instance != u32::MAX);
        }
        if lists != known {
            self.lists.sort_unstable_by_key(|&e| bound[e as usize].instance);
        }
        Ok(())
    }

    pub(super) fn connect(&mut self, session: &Session<'_>, range: Range<usize>) -> Result<()> {
        let instances = &session.instances()[range.clone()];
        let start = range.start;
        for list in [&mut self.first_child, &mut self.last_child, &mut self.next_sibling] {
            list.clear();
            list.resize(range.len(), NIL);
        }
        for (at, instance) in instances.iter().enumerate() {
            let Some(parent) = instance.parent else {
                self.root = self.elements[start + at];
                continue;
            };
            let Some(parent) = (parent as usize).checked_sub(start) else {
                continue;
            };
            match self.last_child[parent] {
                NIL => self.first_child[parent] = at as u32,
                before => self.next_sibling[before as usize] = at as u32,
            }
            self.last_child[parent] = at as u32;
        }
        for (at, instance) in instances.iter().enumerate() {
            self.children.clear();
            let mut child = self.first_child[at];
            while child != NIL {
                self.children.push(self.elements[start + child as usize]);
                child = self.next_sibling[child as usize];
            }
            self.adopt_children(self.elements[start + at]);
            if instance.kind == Kind::ForEach as u8
                && let Some((count, _)) = session.lazy_rows(instance.identity)
            {
                self.lists.push(self.elements[start + at]);
                self.fill_rows(session, start + at, count as usize)?;
            }
        }
        Ok(())
    }
}
