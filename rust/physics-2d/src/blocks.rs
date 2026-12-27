use std::iter::Flatten;
use std::ops::{Index, IndexMut};
use std::slice;

pub const BLOCK: usize = 64;
const SPARE: usize = 2;

#[derive(Clone, Debug)]
pub struct Blocks<T> {
    blocks: Vec<Vec<T>>,
    len: usize,
}

impl<T> Default for Blocks<T> {
    fn default() -> Self {
        Self { blocks: Vec::new(), len: 0 }
    }
}

impl<T> Blocks<T> {
    pub fn len(&self) -> usize {
        self.len
    }

    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    pub fn bytes(&self) -> usize {
        let items: usize = self.blocks.iter().map(|block| block.capacity() * size_of::<T>()).sum();
        items + self.blocks.capacity() * size_of::<Vec<T>>()
    }

    #[inline]
    pub fn get(&self, i: usize) -> Option<&T> {
        self.blocks.get(i / BLOCK)?.get(i % BLOCK)
    }

    pub fn push(&mut self, item: T) {
        let block = self.len / BLOCK;
        if block == self.blocks.len() {
            self.blocks.push(Vec::with_capacity(BLOCK));
        }
        self.blocks[block].push(item);
        self.len += 1;
    }

    pub fn swap_remove(&mut self, i: usize) {
        assert!(i < self.len);
        let last = (self.len - 1) / BLOCK;
        let Some(item) = self.blocks[last].pop() else { return };
        self.len -= 1;
        if i < self.len {
            self[i] = item;
        }
        self.blocks.truncate(last + SPARE);
    }

    pub fn iter(&self) -> Flatten<slice::Iter<'_, Vec<T>>> {
        self.into_iter()
    }

    pub fn iter_mut(&mut self) -> impl Iterator<Item = &mut T> {
        self.blocks.iter_mut().flatten()
    }

    pub(crate) fn blocks(&self) -> &[Vec<T>] {
        &self.blocks
    }

    pub(crate) fn block_mut(&mut self, block: usize) -> &mut [T] {
        &mut self.blocks[block]
    }

    pub(crate) fn blocks_mut(&mut self) -> &mut [Vec<T>] {
        let used = self.len.div_ceil(BLOCK);
        &mut self.blocks[..used]
    }
}

impl<'a, T> IntoIterator for &'a Blocks<T> {
    type Item = &'a T;
    type IntoIter = Flatten<slice::Iter<'a, Vec<T>>>;

    fn into_iter(self) -> Self::IntoIter {
        self.blocks.iter().flatten()
    }
}

impl<T> Index<usize> for Blocks<T> {
    type Output = T;

    #[inline]
    fn index(&self, i: usize) -> &T {
        &self.blocks[i / BLOCK][i % BLOCK]
    }
}

impl<T> IndexMut<usize> for Blocks<T> {
    #[inline]
    fn index_mut(&mut self, i: usize) -> &mut T {
        &mut self.blocks[i / BLOCK][i % BLOCK]
    }
}

impl<T> FromIterator<T> for Blocks<T> {
    fn from_iter<I: IntoIterator<Item = T>>(items: I) -> Self {
        let mut blocks = Self::default();
        items.into_iter().for_each(|item| blocks.push(item));
        blocks
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_the_order_of_a_plain_list() {
        let (mut blocks, mut plain) = (Blocks::default(), Vec::new());
        let mut state = 7u32;
        for round in 0..5_000 {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            let grows = if round < 2_500 { state >> 30 != 0 } else { state >> 30 == 0 };
            if grows || plain.is_empty() {
                blocks.push(round);
                plain.push(round);
            } else {
                let i = (state >> 8) as usize % plain.len();
                blocks.swap_remove(i);
                plain.swap_remove(i);
            }
            assert_eq!(blocks.len(), plain.len());
        }
        assert!(plain.len() < 2_000);
        assert!(blocks.iter().eq(&plain));
        assert!((0..plain.len()).all(|i| blocks[i] == plain[i]));
        assert_eq!(blocks.get(plain.len()), None);
        assert!(blocks.blocks_mut().iter().all(|block| !block.is_empty()));
        assert!(blocks.bytes() < (plain.len() + 3 * BLOCK) * 4 + 2_000);
    }
}
