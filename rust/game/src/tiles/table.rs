use super::{GID_MASK, Tilemap};
use crate::MAX_CELLS;
use loom_strings::canonical;
use std::{borrow::Cow, collections::HashMap, sync::Arc};

const DENSE_GIDS: usize = 1 << 20;
const LARGEST_GAP: u32 = 8;
pub(super) const BLOCK: usize = 16;

#[derive(Clone, Debug, Default)]
pub struct CodeTable {
    dense: Vec<u32>,
    starts: Vec<u32>,
    offsets: Vec<usize>,
    codes: Vec<u32>,
    pub(super) names: Vec<Arc<str>>,
}

impl CodeTable {
    pub fn new(map: &Tilemap, cells: usize) -> Self {
        let mut table = Self::default();
        let mut entries = Vec::with_capacity(map.tilesets.iter().map(|tileset| tileset.tiles.len()).sum());
        let mut known: HashMap<Cow<str>, u32> = HashMap::new();
        for (index, tileset) in map.tilesets.iter().enumerate() {
            let first = tileset.first_gid;
            if first > GID_MASK || map.tilesets[..index].iter().any(|earlier| earlier.first_gid == first) {
                continue;
            }
            let later = map.tilesets.iter().map(|other| other.first_gid).filter(|&other| other > first).min();
            let end = later.map_or(GID_MASK + 1, |later| later.min(GID_MASK + 1)) - first;
            let end =
                u32::try_from(tileset.tile_count).ok().filter(|&count| count > 0).map_or(end, |count| count.min(end));
            for (&local, info) in tileset.tiles.range(u32::from(first == 0)..end) {
                let mut code = u32::from(info.collision.code());
                if let Some(trigger) = info.trigger.as_deref().filter(|trigger| !trigger.is_empty()) {
                    let id = *known.entry(canonical(trigger)).or_insert_with(|| {
                        table.names.push(trigger.into());
                        table.names.len() as u32
                    });
                    code |= id << 8;
                }
                if code != 0 {
                    entries.push((first + local, code));
                }
            }
        }
        entries.sort_unstable_by_key(|entry| entry.0);
        let Some(&(last, _)) = entries.last() else { return table };
        if (last as usize) < DENSE_GIDS && last as usize <= cells.min(MAX_CELLS).saturating_mul(4).max(4096) {
            table.dense = vec![0; last as usize + 1];
            for (gid, code) in entries {
                table.dense[gid as usize] = code;
            }
            return table;
        }
        let mut next = 0;
        for (gid, code) in entries {
            if table.starts.is_empty() || gid - next > LARGEST_GAP {
                table.starts.push(gid);
                table.offsets.push(table.codes.len());
            } else {
                table.codes.resize(table.codes.len() + (gid - next) as usize, 0);
            }
            table.codes.push(code);
            next = gid + 1;
        }
        table.offsets.push(table.codes.len());
        table
    }

    pub fn is_empty(&self) -> bool {
        self.dense.is_empty() && self.codes.is_empty()
    }

    pub(super) fn gather(&self, codes: &mut [u32], gids: &[u32]) -> u32 {
        let (blocks, rest) = gids.as_chunks::<BLOCK>();
        let (filled, open) = codes.split_at_mut(blocks.len() * BLOCK);
        let mut any = 0;
        for (codes, gids) in filled.as_chunks_mut::<BLOCK>().0.iter_mut().zip(blocks) {
            let first = gids[0];
            if gids.iter().fold(0, |different, gid| different | (gid ^ first)) == 0 {
                let code = self.code(first);
                *codes = [
                    code, code, code, code, code, code, code, code, code, code, code, code, code, code, code, code,
                ];
                any |= code;
            } else {
                any |= self.gather_each(codes, gids);
            }
        }
        let (last, empty) = open.split_at_mut(rest.len());
        empty.fill(0);
        any | self.gather_each(last, rest)
    }

    #[inline(always)]
    fn gather_each(&self, codes: &mut [u32], gids: &[u32]) -> u32 {
        let mut any = 0;
        if self.starts.is_empty() {
            for (code, gid) in codes.iter_mut().zip(gids) {
                *code = self.dense.get((gid & GID_MASK) as usize).copied().unwrap_or(0);
                any |= *code;
            }
        } else {
            let (mut last, mut found) = (0, 0);
            for (code, &gid) in codes.iter_mut().zip(gids) {
                if gid != last {
                    (last, found) = (gid, self.search(gid & GID_MASK));
                }
                *code = found;
                any |= found;
            }
        }
        any
    }

    pub(super) fn code(&self, gid: u32) -> u32 {
        let gid = gid & GID_MASK;
        if self.starts.is_empty() { self.dense.get(gid as usize).copied().unwrap_or(0) } else { self.search(gid) }
    }

    fn search(&self, gid: u32) -> u32 {
        let Some(segment) = self.starts.partition_point(|&start| start <= gid).checked_sub(1) else { return 0 };
        let place = self.offsets[segment] + (gid - self.starts[segment]) as usize;
        if place < self.offsets[segment + 1] { self.codes[place] } else { 0 }
    }
}
