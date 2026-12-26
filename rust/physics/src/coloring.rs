use core::ops::Range;

use crate::islands::{BodyFlags, CONTACT_TOUCHING, IslandState};

pub trait ColoringContact {
    fn body_a(&self) -> i32;
    fn body_b(&self) -> i32;
    fn flags(&self) -> u8;
    fn color(&self) -> u8;
    fn set_color(&mut self, color: u8);
}

#[derive(Clone, Debug)]
pub struct ContactColoring {
    pub slots: Vec<i32>,
    most_points: usize,
    taken: Vec<u32>,
    counts: Vec<i32>,
    starts: Vec<i32>,
    spans: Vec<i32>,
}

impl ContactColoring {
    pub const OVERFLOW: usize = 24;
    pub const SHARED: usize = 20;
    pub const LANES: usize = 4;

    pub fn new(most_points: usize) -> Self {
        Self {
            slots: Vec::new(),
            most_points,
            taken: Vec::new(),
            counts: Vec::new(),
            starts: Vec::new(),
            spans: Vec::new(),
        }
    }

    #[inline(always)]
    pub fn most_points(&self) -> usize {
        self.most_points
    }

    #[inline(always)]
    pub fn bytes(&self) -> usize {
        (self.slots.capacity()
            + self.taken.capacity()
            + self.counts.capacity()
            + self.starts.capacity()
            + self.spans.capacity())
            * 4
    }

    pub fn begin(&mut self, bodies: usize) {
        self.taken.clear();
        self.taken.resize(bodies, 0);
        self.counts.clear();
        self.counts.resize((Self::OVERFLOW + 1) * self.most_points, 0);
    }

    #[inline(always)]
    pub fn pick(&mut self, a: usize, b: usize, dynamic_a: bool, dynamic_b: bool) -> usize {
        if dynamic_a && dynamic_b {
            let free = !(self.taken[a] | self.taken[b]) & ((1u32 << Self::SHARED) - 1);
            if free == 0 {
                return Self::OVERFLOW;
            }
            let color = free.trailing_zeros() as usize;
            self.taken[a] |= 1u32 << color;
            self.taken[b] |= 1u32 << color;
            return color;
        }
        if !(dynamic_a || dynamic_b) {
            return Self::OVERFLOW;
        }
        let body = if dynamic_a { a } else { b };
        let free = !self.taken[body] & ((1u32 << Self::OVERFLOW) - 2);
        if free == 0 {
            return Self::OVERFLOW;
        }
        let color = free.trailing_zeros() as usize;
        self.taken[body] |= 1u32 << color;
        color
    }

    #[inline(always)]
    pub fn count(&mut self, color: usize, points: usize) -> u8 {
        let key = color * self.most_points + points - 1;
        self.counts[key] += 1;
        key as u8
    }

    pub fn lay_out(&mut self) -> (usize, usize) {
        self.starts.clear();
        self.spans.clear();
        let mut points = 0usize;
        for key in 0..self.counts.len() {
            self.starts.push(self.spans.len() as i32);
            let n = self.counts[key] as usize;
            let each = key % self.most_points + 1;
            let bundles = if key / self.most_points == Self::OVERFLOW {
                n
            } else {
                n.div_ceil(Self::LANES)
            };
            for _ in 0..bundles {
                self.spans.push(((points << 3) | each) as i32);
                points += each;
            }
            self.counts[key] = 0;
        }
        self.starts.push(self.spans.len() as i32);
        self.slots.clear();
        self.slots.resize(self.spans.len() * Self::LANES, -1);
        (self.spans.len(), points)
    }

    #[inline(always)]
    pub fn place(&mut self, contact: i32, color: u8) {
        let key = color as usize;
        let n = self.counts[key] as usize;
        let first = self.starts[key] as usize;
        self.counts[key] += 1;
        let index = if key / self.most_points == Self::OVERFLOW {
            (first + n) * Self::LANES
        } else {
            first * Self::LANES + n
        };
        self.slots[index] = contact;
    }

    #[inline(always)]
    pub fn span(&self, bundle: usize) -> (usize, usize) {
        let span = self.spans[bundle] as usize;
        (span >> 3, span & 7)
    }

    #[inline(always)]
    pub fn bundles_of(&self, color: usize) -> Range<usize> {
        let start = self.starts[color * self.most_points] as usize;
        let end = self.starts[(color + 1) * self.most_points] as usize;
        start..end
    }

    pub fn color_contacts<C, S, F>(
        &mut self,
        contacts: &mut [C],
        states: &[S],
        solved: &mut Vec<i32>,
        bodies: usize,
        active_mask: u8,
        mut points: F,
    ) -> (usize, usize)
    where
        C: ColoringContact,
        S: IslandState,
        F: FnMut(&C, usize) -> usize,
    {
        self.begin(if contacts.is_empty() { 0 } else { bodies });
        solved.clear();
        solved.reserve(contacts.len());
        for (i, contact) in contacts.iter_mut().enumerate() {
            if (contact.flags() & active_mask) != CONTACT_TOUCHING {
                continue;
            }
            let a = contact.body_a() as usize;
            let b = contact.body_b() as usize;
            let fa = states[a].flags();
            let fb = states[b].flags();
            if ((fa | fb) & BodyFlags::AWAKE) == 0 {
                continue;
            }
            let assigned = self.pick(
                a,
                b,
                (fa & BodyFlags::DYNAMIC) != 0,
                (fb & BodyFlags::DYNAMIC) != 0,
            );
            let point_count = points(contact, assigned);
            contact.set_color(self.count(assigned, point_count));
            solved.push(i as i32);
        }
        let total = self.lay_out();
        for &id in solved.iter() {
            self.place(id, contacts[id as usize].color());
        }
        total
    }
}
