use crate::field::{Field, Field256, Field384, Field521};
use crate::number::{Modulus, add, is_less, subtract};

struct Numbers(u64);

impl Numbers {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn below<const N: usize>(&mut self, prime: &[u64; N]) -> [u64; N] {
        const EDGES: [u64; 9] = [
            0,
            1,
            u64::MAX,
            u64::MAX - 1,
            0xffff_ffff,
            0xffff_ffff_0000_0000,
            0xffff_ffff_0000_0001,
            1 << 63,
            (1 << 58) - 1,
        ];
        loop {
            let is_edge = (self.next() >> 40).is_multiple_of(2);
            let mut words = prime.map(|_| match is_edge {
                true => EDGES[(self.next() >> 33) as usize % EDGES.len()],
                false => self.next(),
            });
            if (self.next() >> 40).is_multiple_of(8) {
                words = *prime;
                words[0] = words[0].wrapping_sub(1 + (self.next() >> 62));
            }
            if N == 9 {
                words[8] &= 0x1ff;
            }
            if is_less(&words, prime) {
                return words;
            }
        }
    }
}

fn check<F: Field<N>, const N: usize>() {
    let mut numbers = Numbers(0x9e37_79b9_7f4a_7c15);
    let prime = F::PRIME;
    let ring = Modulus::new(prime).unwrap();
    for round in 0..3_000 {
        let (left, right) = (numbers.below(&prime), numbers.below(&prime));
        let (a, b) = (F::new(left), F::new(right));
        let (mut total, mut rest) = (left, left);
        if add(&mut total, &right) || !is_less(&total, &prime) {
            subtract(&mut total, &prime);
        }
        if subtract(&mut rest, &right) {
            add(&mut rest, &prime);
        }
        assert!(a * b == F::new(ring.multiply(&ring.enter(&left), &right)));
        assert!(a + b == F::new(total));
        assert!(a - b == F::new(rest));
        assert!(a.squared() == a * a);
        assert!((a - b) * (a + b) == a.squared() - b.squared());
        assert_eq!(a == b, left == right);
        assert!(a - F::new(left) == F::ZERO);
        if round % 100 == 0 && a != F::ZERO {
            assert!(a * a.inverse() == F::ONE);
            assert!(F::new(ring.inverse(&left)) == a.inverse());
        }
    }
}

#[test]
fn fields_agree_with_the_general_arithmetic() {
    check::<Field256, 4>();
    check::<Field384, 6>();
    check::<Field521, 9>();
}
