use std::{f64::consts::PI, sync::OnceLock};

#[derive(Clone, Copy, Default)]
struct Point {
    real: f32,
    imaginary: f32,
}

impl Point {
    fn phase(angle: f64, scale: f64) -> Self {
        Self {
            real: (angle.cos() * scale) as f32,
            imaginary: (angle.sin() * scale) as f32,
        }
    }

    fn turned(self, other: Self) -> Self {
        Self {
            real: self.real * other.real - self.imaginary * other.imaginary,
            imaginary: self.real * other.imaginary + self.imaginary * other.real,
        }
    }

    fn sum(self, other: Self) -> Self {
        Self {
            real: self.real + other.real,
            imaginary: self.imaginary + other.imaginary,
        }
    }

    fn difference(self, other: Self) -> Self {
        Self {
            real: self.real - other.real,
            imaginary: self.imaginary - other.imaginary,
        }
    }
}

struct Plan {
    twists: Vec<[Point; 4]>,
    roots: Vec<[Point; 4]>,
    order: Vec<usize>,
}

pub(crate) struct Transform {
    plan: &'static Plan,
    points: Vec<[Point; 4]>,
}

static PLANS: [[OnceLock<Plan>; 8]; 2] = [const { [const { OnceLock::new() }; 8] }; 2];

impl Plan {
    fn new(size: usize, divisor: f64) -> Self {
        let count = size / 8;
        let scale = 1.0 / divisor.sqrt();
        let twists = (0..count)
            .map(|i| {
                std::array::from_fn(|lane| {
                    Point::phase(PI / size as f64 * ((i * 4 + lane) as f64 + 0.125), scale)
                })
            })
            .collect();
        let mut roots = Vec::with_capacity(count - 1);
        let mut span = 1;
        while span < count {
            for i in 0..span {
                roots.push(std::array::from_fn(|lane| {
                    let index = (i * 4 + lane) * (count / 2 / span);
                    Point::phase(2.0 * PI * index as f64 / (size / 2) as f64, 1.0)
                }));
            }
            span *= 2;
        }
        let width = count.trailing_zeros();
        let order = (0..count)
            .map(|i| i.reverse_bits() >> (usize::BITS - width))
            .collect();
        Self {
            twists,
            roots,
            order,
        }
    }
}

impl Transform {
    pub(crate) fn new(size: usize, divisor: f64) -> Option<Self> {
        if !(32..=4096).contains(&size) || !size.is_power_of_two() {
            return None;
        }
        let class = if divisor == 1.0 {
            0
        } else if divisor == size as f64 * 32768.0 {
            1
        } else {
            return None;
        };
        let slot = (size.trailing_zeros() - 5) as usize;
        let plan = PLANS[class][slot].get_or_init(|| Plan::new(size, divisor));
        Some(Self {
            plan,
            points: vec![[Point::default(); 4]; size / 8],
        })
    }
    pub(crate) fn inverse(&mut self, spectrum: &[f32], output: &mut [f32]) -> Option<()> {
        let count = self.points.len();
        let size = count * 8;
        let spectrum = spectrum.get(..size)?;
        let output = output.get_mut(..2 * size)?;
        for i in 0..count / 4 {
            for lane in 0..4 {
                let point = |index: usize| {
                    Point {
                        real: spectrum[size - 1 - (index * 4 + lane) * 2],
                        imaginary: spectrum[(index * 4 + lane) * 2],
                    }
                    .turned(self.plan.twists[index][lane])
                };
                let even = point(i);
                let odd = point(i + count / 2);
                let later = point(i + count / 4);
                let latest = point(i + 3 * count / 4);
                let a = even.sum(odd);
                let b = later.sum(latest);
                let c = even.difference(odd);
                let d = later.difference(latest);
                let d = Point {
                    real: -d.imaginary,
                    imaginary: d.real,
                };
                self.points[self.plan.order[i * 4 + lane]] =
                    [a.sum(b), c.sum(d), a.difference(b), c.difference(d)];
            }
        }
        let mut span = 1;
        while span < count {
            let roots = &self.plan.roots[span - 1..2 * span - 1];
            for block in self.points.chunks_exact_mut(2 * span) {
                let (left, right) = block.split_at_mut(span);
                for ((lo, hi), root) in left.iter_mut().zip(right).zip(roots) {
                    for lane in 0..4 {
                        let low = lo[lane];
                        let high = hi[lane].turned(root[lane]);
                        lo[lane] = low.sum(high);
                        hi[lane] = low.difference(high);
                    }
                }
            }
            span *= 2;
        }
        for (point, twist) in self.points.iter_mut().zip(&self.plan.twists) {
            for lane in 0..4 {
                point[lane] = point[lane].turned(twist[lane]);
            }
        }
        let (first, rest) = output.split_at_mut(count * 4);
        let (second, rest) = rest.split_at_mut(count * 4);
        let (third, fourth) = rest.split_at_mut(count * 4);
        for (i, (((first, second), third), fourth)) in first
            .as_chunks_mut::<8>()
            .0
            .iter_mut()
            .zip(second.as_chunks_mut::<8>().0.iter_mut())
            .zip(third.as_chunks_mut::<8>().0.iter_mut())
            .zip(fourth.as_chunks_mut::<8>().0.iter_mut())
            .enumerate()
        {
            let inner = self.points[count / 2 + i];
            let mirrored = self.points[count / 2 - 1 - i];
            let outer = self.points[i];
            let last = self.points[count - 1 - i];
            for lane in 0..4 {
                let k = lane * 2;
                let m = 3 - lane;
                first[k] = inner[lane].imaginary;
                first[k + 1] = -mirrored[m].real;
                second[k] = outer[lane].real;
                second[k + 1] = -last[m].imaginary;
                third[k] = inner[lane].real;
                third[k + 1] = -mirrored[m].imaginary;
                fourth[k] = -outer[lane].imaginary;
                fourth[k + 1] = last[m].real;
            }
        }
        Some(())
    }
}
