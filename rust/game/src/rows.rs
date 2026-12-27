#[derive(Clone, Copy, Default)]
pub(crate) struct Rows {
    columns: u32,
    factor: u64,
}

impl Rows {
    pub(crate) fn new(columns: usize) -> Self {
        Self { columns: columns as u32, factor: (1u64 << 63).div_ceil(columns as u64) }
    }

    pub(crate) fn columns(self) -> usize {
        self.columns as usize
    }

    #[inline(always)]
    pub(crate) fn split(self, index: u32) -> [u32; 2] {
        let row = ((u128::from(index) * u128::from(self.factor)) >> 63) as u32;
        [index - row * self.columns, row]
    }
}

#[cfg(test)]
mod tests {
    use super::Rows;

    #[test]
    fn splitting_matches_division() {
        for columns in (1..70).chain([255, 1000, 4097, 65_535, 1 << 20, (1 << 31) - 2, (1 << 31) - 1]) {
            let rows = Rows::new(columns);
            let last = (1u32 << 31) - 1;
            let near = (0..300).flat_map(|row| {
                let edge = (row * 7_919_333 % last as usize) / columns * columns;
                [edge.saturating_sub(1), edge, edge + 1, edge + columns - 1]
            });
            for index in near.map(|index| index.min(last as usize) as u32).chain([0, last - 1, last]) {
                assert_eq!(rows.split(index), [index % columns as u32, index / columns as u32]);
            }
        }
    }
}
