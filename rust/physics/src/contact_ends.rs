#[derive(Clone, Copy, Debug)]
struct Link {
    next: i32,
    previous: i32,
}

#[derive(Clone, Debug, Default)]
pub struct ContactEnds {
    heads: Vec<i32>,
    links: Vec<Link>,
}

impl ContactEnds {
    pub const FEWEST: usize = 256;
    pub const ENOUGH: usize = 512;

    pub const fn new() -> Self {
        Self {
            heads: Vec::new(),
            links: Vec::new(),
        }
    }

    #[inline(always)]
    pub fn bytes(&self) -> usize {
        self.heads.capacity() * core::mem::size_of::<i32>()
            + self.links.capacity() * core::mem::size_of::<Link>()
    }

    #[inline(always)]
    pub fn len(&self) -> usize {
        self.links.len() / 2
    }

    #[inline(always)]
    pub fn is_empty(&self) -> bool {
        self.links.is_empty()
    }

    #[inline(always)]
    pub fn body_count(&self) -> usize {
        self.heads.len()
    }

    pub fn add_body(&mut self) {
        self.heads.push(-1);
    }

    pub fn ensure_bodies(&mut self, bodies: usize) {
        if self.heads.len() < bodies {
            self.heads.resize(bodies, -1);
        }
    }

    pub fn fill<I>(&mut self, bodies: usize, contacts: I)
    where
        I: IntoIterator<Item = (i32, i32)>,
    {
        self.heads.clear();
        self.heads.resize(bodies, -1);
        self.links.clear();
        let iter = contacts.into_iter();
        let (lower, _) = iter.size_hint();
        self.links.reserve(lower * 2);
        for (a, b) in iter {
            self.add(a, b);
        }
    }

    pub fn clear(&mut self) {
        self.heads.clear();
        self.links.clear();
    }

    pub fn add(&mut self, a: i32, b: i32) {
        self.push(a);
        self.push(b);
    }

    pub fn remove(&mut self, contact: usize, a: i32, b: i32, last_a: i32, last_b: i32) {
        let end = (contact * 2) as i32;
        let last_contact = self.links.len() / 2 - 1;
        self.unlink(end, a);
        self.unlink(end + 1, b);
        if contact != last_contact {
            self.move_contact(last_contact, contact, last_a, last_b);
        }
        self.links.pop();
        self.links.pop();
    }

    pub fn move_contact(&mut self, from: usize, to: usize, a: i32, b: i32) {
        let src = (from * 2) as i32;
        let dst = (to * 2) as i32;
        if src != dst {
            self.move_end(src, dst, a);
            self.move_end(src + 1, dst + 1, b);
        }
    }

    pub fn contacts_of(&self, body: i32, limit: usize) -> Option<Vec<i32>> {
        let mut found = Vec::with_capacity(limit.min(16));
        let mut end = self.heads[body as usize];
        while end >= 0 {
            if found.len() >= limit {
                return None;
            }
            found.push(end >> 1);
            end = self.links[end as usize].next;
        }
        found.sort_unstable();
        Some(found)
    }

    fn push(&mut self, body: i32) {
        let end = self.links.len() as i32;
        let next = self.heads[body as usize];
        self.links.push(Link { next, previous: -1 });
        if next >= 0 {
            self.links[next as usize].previous = end;
        }
        self.heads[body as usize] = end;
    }

    fn unlink(&mut self, end: i32, body: i32) {
        let link = self.links[end as usize];
        if link.previous >= 0 {
            self.links[link.previous as usize].next = link.next;
        } else {
            self.heads[body as usize] = link.next;
        }
        if link.next >= 0 {
            self.links[link.next as usize].previous = link.previous;
        }
    }

    fn move_end(&mut self, end: i32, place: i32, body: i32) {
        let link = self.links[end as usize];
        self.links[place as usize] = link;
        if link.previous >= 0 {
            self.links[link.previous as usize].next = place;
        } else {
            self.heads[body as usize] = place;
        }
        if link.next >= 0 {
            self.links[link.next as usize].previous = place;
        }
    }
}
