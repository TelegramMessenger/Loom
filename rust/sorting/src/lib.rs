#![forbid(unsafe_code)]

pub fn sort(order: &mut [usize], precedes: impl Fn(usize, usize) -> bool) {
    let mut minimum = order.len();
    let mut remainder = 0;
    while minimum >= 64 {
        remainder |= minimum & 1;
        minimum >>= 1;
    }
    minimum += remainder;
    let mut runs: Vec<usize> = Vec::new();
    let mut scratch = Vec::new();
    let mut start = 0;
    while start < order.len() {
        let mut end = start + 1;
        if order.len() >= 64 && end < order.len() {
            let descending = precedes(order[end], order[start]);
            end += 1;
            while end < order.len() && precedes(order[end], order[end - 1]) == descending {
                end += 1;
            }
            if descending {
                order[start..end].reverse();
            }
        }
        while end < (start + minimum).min(order.len()) {
            let mut i = end;
            while i > start && precedes(order[i], order[i - 1]) {
                order.swap(i, i - 1);
                i -= 1;
            }
            end += 1;
        }
        runs.push(start);
        start = end;
        while runs.len() > 1 {
            let n = runs.len();
            let last = end - runs[n - 1];
            let middle = runs[n - 1] - runs[n - 2];
            let merge = if n >= 3 && runs[n - 2] - runs[n - 3] <= middle + last
                || n >= 4 && runs[n - 3] - runs[n - 4] <= runs[n - 1] - runs[n - 3]
            {
                if runs[n - 2] - runs[n - 3] < last {
                    n - 2
                } else {
                    n - 1
                }
            } else if middle <= last || end == order.len() {
                n - 1
            } else {
                break;
            };
            let lo = runs[merge - 1];
            let hi = runs.get(merge + 1).copied().unwrap_or(end);
            let mid = runs.remove(merge);
            scratch.clear();
            if mid - lo < hi - mid {
                scratch.extend_from_slice(&order[lo..mid]);
                let (mut left, mut right) = (0, mid);
                for dst in lo..hi {
                    if left == scratch.len() {
                        break;
                    }
                    order[dst] = if right < hi && precedes(order[right], scratch[left]) {
                        right += 1;
                        order[right - 1]
                    } else {
                        left += 1;
                        scratch[left - 1]
                    };
                }
            } else {
                scratch.extend_from_slice(&order[mid..hi]);
                let (mut left, mut right) = (mid, scratch.len());
                for dst in (lo..hi).rev() {
                    if right == 0 {
                        break;
                    }
                    order[dst] = if left > lo && precedes(scratch[right - 1], order[left - 1]) {
                        left -= 1;
                        order[left]
                    } else {
                        right -= 1;
                        scratch[right]
                    };
                }
            }
        }
    }
}
