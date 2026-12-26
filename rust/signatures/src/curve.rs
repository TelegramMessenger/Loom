use crate::field::{Field, Field256, Field384, Field521};
use crate::number::{Modulus, add, is_less, read};
use std::sync::LazyLock;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Curve {
    P256,
    P384,
    P521,
}

impl Curve {
    pub fn named(identifier: &[u8]) -> Option<Self> {
        match identifier {
            [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07] => Some(Self::P256),
            [0x2b, 0x81, 0x04, 0x00, 0x22] => Some(Self::P384),
            [0x2b, 0x81, 0x04, 0x00, 0x23] => Some(Self::P521),
            _ => None,
        }
    }

    pub fn verify(self, r: &[u8], s: &[u8], digest: &[u8], point: &[u8]) -> bool {
        match self {
            Self::P256 => check(&GROUP_256, r, s, digest, point),
            Self::P384 => check(&GROUP_384, r, s, digest, point),
            Self::P521 => check(&GROUP_521, r, s, digest, point),
        }
    }
}

fn check<F: Field<N>, const N: usize>(
    group: &Option<Group<F, N>>,
    r: &[u8],
    s: &[u8],
    digest: &[u8],
    point: &[u8],
) -> bool {
    let group = group.as_ref();
    group.and_then(|group| group.check(r, s, digest, point)) == Some(true)
}

static GROUP_256: LazyLock<Option<Group<Field256, 4>>> = LazyLock::new(|| {
    Group::new(
        32,
        [
            0xf3b9_cac2_fc63_2551,
            0xbce6_faad_a717_9e84,
            u64::MAX,
            0xffff_ffff_0000_0000,
        ],
        [
            0x3bce_3c3e_27d2_604b,
            0x651d_06b0_cc53_b0f6,
            0xb3eb_bd55_7698_86bc,
            0x5ac6_35d8_aa3a_93e7,
        ],
        [
            0xf4a1_3945_d898_c296,
            0x7703_7d81_2deb_33a0,
            0xf8bc_e6e5_63a4_40f2,
            0x6b17_d1f2_e12c_4247,
        ],
        [
            0xcbb6_4068_37bf_51f5,
            0x2bce_3357_6b31_5ece,
            0x8ee7_eb4a_7c0f_9e16,
            0x4fe3_42e2_fe1a_7f9b,
        ],
    )
});

static GROUP_384: LazyLock<Option<Group<Field384, 6>>> = LazyLock::new(|| {
    Group::new(
        48,
        [
            0xecec_196a_ccc5_2973,
            0x581a_0db2_48b0_a77a,
            0xc763_4d81_f437_2ddf,
            u64::MAX,
            u64::MAX,
            u64::MAX,
        ],
        [
            0x2a85_c8ed_d3ec_2aef,
            0xc656_398d_8a2e_d19d,
            0x0314_088f_5013_875a,
            0x181d_9c6e_fe81_4112,
            0x988e_056b_e3f8_2d19,
            0xb331_2fa7_e23e_e7e4,
        ],
        [
            0x3a54_5e38_7276_0ab7,
            0x5502_f25d_bf55_296c,
            0x59f7_41e0_8254_2a38,
            0x6e1d_3b62_8ba7_9b98,
            0x8eb1_c71e_f320_ad74,
            0xaa87_ca22_be8b_0537,
        ],
        [
            0x7a43_1d7c_90ea_0e5f,
            0x0a60_b1ce_1d7e_819d,
            0xe9da_3113_b5f0_b8c0,
            0xf8f4_1dbd_289a_147c,
            0x5d9e_98bf_9292_dc29,
            0x3617_de4a_9626_2c6f,
        ],
    )
});

static GROUP_521: LazyLock<Option<Group<Field521, 9>>> = LazyLock::new(|| {
    Group::new(
        66,
        [
            0xbb6f_b71e_9138_6409,
            0x3bb5_c9b8_899c_47ae,
            0x7fcc_0148_f709_a5d0,
            0x5186_8783_bf2f_966b,
            0xffff_ffff_ffff_fffa,
            u64::MAX,
            u64::MAX,
            u64::MAX,
            0x1ff,
        ],
        [
            0xef45_1fd4_6b50_3f00,
            0x3573_df88_3d2c_34f1,
            0x1652_c0bd_3bb1_bf07,
            0x5619_3951_ec7e_937b,
            0xb8b4_8991_8ef1_09e1,
            0xa2da_725b_99b3_15f3,
            0x929a_21a0_b685_40ee,
            0x953e_b961_8e1c_9a1f,
            0x51,
        ],
        [
            0xf97e_7e31_c2e5_bd66,
            0x3348_b3c1_856a_429b,
            0xfe1d_c127_a2ff_a8de,
            0xa14b_5e77_efe7_5928,
            0xf828_af60_6b4d_3dba,
            0x9c64_8139_053f_b521,
            0x9e3e_cb66_2395_b442,
            0x858e_06b7_0404_e9cd,
            0xc6,
        ],
        [
            0x88be_9476_9fd1_6650,
            0x353c_7086_a272_c240,
            0xc550_b901_3fad_0761,
            0x97ee_7299_5ef4_2640,
            0x17af_bd17_273e_662c,
            0x98f5_4449_579b_4468,
            0x5c8a_5fb4_2c7d_1bd9,
            0x3929_6a78_9a3b_c004,
            0x118,
        ],
    )
});

#[derive(Clone, Copy)]
struct Point<F> {
    x: F,
    y: F,
    z: F,
}

impl<F: Copy> Point<F> {
    fn signed<const N: usize>(self, digit: i32) -> Self
    where
        F: Field<N>,
    {
        let y = if digit > 0 { self.y } else { F::ZERO - self.y };
        Self { y, ..self }
    }
}

struct Entry<F> {
    point: Point<F>,
    square: F,
    cube: F,
}

struct Group<F, const N: usize> {
    size: usize,
    order: Modulus<[u64; N]>,
    b: F,
    table: Vec<Point<F>>,
}

impl<F: Field<N>, const N: usize> Group<F, N> {
    fn new(size: usize, order: [u64; N], b: [u64; N], x: [u64; N], y: [u64; N]) -> Option<Self> {
        let base = Point {
            x: F::new(x),
            y: F::new(y),
            z: F::ONE,
        };
        Some(Self {
            size,
            order: Modulus::new(order)?,
            b: F::new(b),
            table: flat(&odd(base, 32)),
        })
    }

    fn check(&self, r: &[u8], s: &[u8], digest: &[u8], point: &[u8]) -> Option<bool> {
        let key = self.decode(point)?;
        let (mut first, mut second, mut hash) = ([0; N], [0; N], [0; N]);
        read(r, &mut first)?;
        read(s, &mut second)?;
        read(digest, &mut hash)?;
        let (r, s, order) = (first, second, &self.order);
        if [r, s]
            .iter()
            .any(|value| *value == [0; N] || !is_less(value, &order.words))
        {
            return None;
        }
        let inverse = order.enter(&order.inverse(&s));
        let mut unit = [0; N];
        unit[0] = 1;
        if order.multiply(&s, &inverse) != unit {
            return None;
        }
        let first = order.multiply(&order.reduce(hash), &inverse);
        let first = self.digits(&first, 7);
        let second = self.digits(&order.multiply(&r, &inverse), 5);
        let entries: Vec<_> = odd(key, 8).into_iter().map(entry).collect();
        let mut sum = Point {
            x: F::ONE,
            y: F::ONE,
            z: F::ZERO,
        };
        for (&first, &second) in first.iter().zip(&second).rev() {
            if sum.z != F::ZERO {
                sum = double(sum);
            }
            if first != 0 {
                let point = self.table[first.unsigned_abs() as usize / 2];
                sum = join(sum, point.signed(first), None);
            }
            if second != 0 {
                let entry = &entries[second.unsigned_abs() as usize / 2];
                sum = join(sum, entry.point.signed(second), Some(entry));
            }
        }
        if sum.z == F::ZERO {
            return None;
        }
        let scale = sum.z.squared();
        let mut other = r;
        let carry = add(&mut other, &order.words);
        Some(
            F::new(r) * scale == sum.x
                || !carry && is_less(&other, &F::PRIME) && F::new(other) * scale == sum.x,
        )
    }

    fn digits(&self, value: &[u64; N], width: usize) -> Vec<i32> {
        let bits = self.size * 8;
        let at = |index: usize| match index < bits {
            true => (value[index / 64] >> (index % 64) & 1) as i32,
            false => 0,
        };
        let mut result = vec![0; bits + 1];
        let (mut carry, mut bit) = (0, 0);
        while bit <= bits {
            if at(bit) + carry != 1 {
                bit += 1;
                continue;
            }
            let digit = (0..width).fold(carry, |digit, index| digit + (at(bit + index) << index));
            carry = digit >> (width - 1);
            result[bit] = digit - (carry << width);
            bit += width;
        }
        result
    }

    fn decode(&self, bytes: &[u8]) -> Option<Point<F>> {
        let (&form, rest) = bytes.split_first()?;
        if form != 4 || rest.len() != 2 * self.size {
            return None;
        }
        let (mut x, mut y) = ([0; N], [0; N]);
        read(&rest[..self.size], &mut x)?;
        read(&rest[self.size..], &mut y)?;
        if !is_less(&x, &F::PRIME) || !is_less(&y, &F::PRIME) {
            return None;
        }
        let (x, y) = (F::new(x), F::new(y));
        let is_on_curve = y.squared() == x.squared() * x - x.tripled() + self.b;
        is_on_curve.then_some(Point { x, y, z: F::ONE })
    }
}

fn entry<F: Field<N>, const N: usize>(point: Point<F>) -> Entry<F> {
    let square = point.z.squared();
    Entry {
        point,
        square,
        cube: square * point.z,
    }
}

fn odd<F: Field<N>, const N: usize>(point: Point<F>, count: usize) -> Vec<Point<F>> {
    let step = entry(double(point));
    std::iter::successors(Some(point), |&last| {
        Some(join(last, step.point, Some(&step)))
    })
    .take(count)
    .collect()
}

fn flat<F: Field<N>, const N: usize>(points: &[Point<F>]) -> Vec<Point<F>> {
    let mut product = F::ONE;
    let mut result = points.to_vec();
    for (point, before) in points.iter().zip(&mut result) {
        before.z = product;
        product = product * point.z;
    }
    let mut inverse = product.inverse();
    for (point, flat) in points.iter().zip(&mut result).rev() {
        let z = inverse * flat.z;
        let square = z.squared();
        inverse = inverse * point.z;
        *flat = Point {
            x: point.x * square,
            y: point.y * (square * z),
            z: F::ONE,
        };
    }
    result
}

fn double<F: Field<N>, const N: usize>(p: Point<F>) -> Point<F> {
    let (zz, yy) = (p.z.squared(), p.y.squared());
    let four = (p.x * yy).doubled().doubled();
    let slope = ((p.x - zz) * (p.x + zz)).tripled();
    let x = slope.squared() - four.doubled();
    Point {
        x,
        y: slope * (four - x) - yy.squared().doubled().doubled().doubled(),
        z: (p.y * p.z).doubled(),
    }
}

fn join<F: Field<N>, const N: usize>(
    p: Point<F>,
    q: Point<F>,
    entry: Option<&Entry<F>>,
) -> Point<F> {
    if p.z == F::ZERO {
        return q;
    }
    let pp = p.z.squared();
    let (left, top) = entry.map_or((p.x, p.y), |entry| (p.x * entry.square, p.y * entry.cube));
    let (width, height) = (q.x * pp - left, q.y * (p.z * pp) - top);
    if width == F::ZERO {
        return match height == F::ZERO {
            true => double(p),
            false => Point {
                x: F::ONE,
                y: F::ONE,
                z: F::ZERO,
            },
        };
    }
    let square = width.squared();
    let (cube, middle) = (square * width, left * square);
    let x = height.squared() - cube - middle.doubled();
    let z = entry.map_or(p.z, |_| p.z * q.z);
    Point {
        x,
        y: height * (middle - x) - top * cube,
        z: z * width,
    }
}
