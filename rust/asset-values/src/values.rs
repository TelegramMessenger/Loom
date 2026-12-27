use crate::record::{distinct, rises, sorted};
use crate::writer::{HEADER_BYTES, MAGIC, Writer};
use crate::{Limits, tag};

const USED: u8 = u8::MAX;

pub type Node = [[u8; 4]; 5];
pub type Edge = [[u8; 4]; 3];

#[derive(Clone, Copy, Debug)]
pub struct Values<'a> {
    nodes: &'a [Node],
    edges: &'a [Edge],
    pool: &'a str,
    unescaped: &'a str,
}

#[derive(Clone, Debug)]
pub enum Value<'a> {
    Null,
    Bool(bool),
    Int(i64),
    Double(f64),
    String(&'a str),
    List(Items<'a>),
    Record(Items<'a>),
}

#[derive(Clone, Debug)]
pub struct Items<'a> {
    values: Values<'a>,
    edges: std::slice::Iter<'a, Edge>,
}

pub fn decode(payload: &[u8], limits: Limits) -> Option<Values<'_>> {
    Values::split(payload, limits).filter(|values| values.are_sound(limits.depth).is_some())
}

fn words<const N: usize>(bytes: &[[u8; 4]; N]) -> [u32; N] {
    bytes.map(u32::from_le_bytes)
}

impl<'a> Values<'a> {
    pub(crate) fn new(reply: &'a [u8], edges: &'a [Edge], pool: &'a str, unescaped: &'a str) -> Self {
        Self { nodes: reply[HEADER_BYTES..].as_chunks().0.as_chunks().0, edges, pool, unescaped }
    }

    pub(crate) fn split(payload: &'a [u8], limits: Limits) -> Option<Self> {
        let (header, body) = payload.as_chunks().0.split_first_chunk()?;
        let [magic, nodes, edges, pool] = words(header);
        let [nodes, edges, pool] = [nodes, edges, pool].map(|count| count as usize);
        if magic != MAGIC || !(1..=limits.nodes).contains(&nodes) || edges != nodes - 1 || pool > limits.input_bytes {
            return None;
        }
        let (nodes, body) = body.split_at_checked(nodes * 5)?;
        let (edges, _) = body.split_at_checked(edges * 3)?;
        let text = &payload[(4 + nodes.len() + edges.len()) * 4..];
        if text.len() != pool {
            return None;
        }
        let pool = str::from_utf8(text).ok()?;
        Some(Self { nodes: nodes.as_chunks().0, edges: edges.as_chunks().0, pool, unescaped: "" })
    }

    fn are_sound(&self, deepest: usize) -> Option<()> {
        let mut depths = Vec::with_capacity(self.nodes.len());
        let (mut next_edge, mut next_text) = (0, 0);
        let is_plain = self.pool.is_ascii();
        let mut take_text = |start: u32, size: u32| {
            let is_next = start as usize == next_text && self.pool.get(next_text..)?.get(..size as usize).is_some();
            next_text += size as usize;
            is_next.then_some(())
        };
        for node in self.nodes {
            let [tag, first, size, low, high] = words(node);
            let mut depth = 0;
            match tag {
                tag::NULL | tag::NO | tag::YES if [first, size, low, high] == [0; 4] => {}
                tag::INT if [first, size] == [0; 2] => {}
                tag::DOUBLE if [first, size] == [0; 2] && f64::from_bits(bits(low, high)).is_finite() => {}
                tag::STRING if [low, high] == [0; 2] => take_text(first, size)?,
                tag::LIST | tag::RECORD if [low, high] == [0; 2] && first as usize == next_edge => {
                    let edges = self.edges[next_edge..].get(..size as usize)?;
                    next_edge += edges.len();
                    for edge in edges {
                        let [child, start, size] = words(edge);
                        let below = std::mem::replace(depths.get_mut(child as usize)?, USED);
                        if usize::from(below) >= deepest {
                            return None;
                        }
                        depth = depth.max(below + 1);
                        if tag == tag::RECORD {
                            take_text(start, size)?;
                        } else if [start, size] != [0; 2] {
                            return None;
                        }
                    }
                    if tag == tag::RECORD && !self.has_unique_keys(edges, is_plain) {
                        return None;
                    }
                }
                _ => return None,
            }
            depths.push(depth);
        }
        (next_edge == self.edges.len() && next_text == self.pool.len()).then_some(())
    }

    fn has_unique_keys(&self, edges: &[Edge], is_plain: bool) -> bool {
        let are_sorted =
            if is_plain { edges.is_sorted_by(|a, b| self.key(a) < self.key(b)) } else { self.are_sorted(edges) };
        are_sorted || distinct(edges.len(), self.keys(edges), false).0.len() == edges.len()
    }

    fn are_sorted(&self, edges: &[Edge]) -> bool {
        edges.is_sorted_by(|a, b| rises(self.key(a), self.key(b)))
    }

    fn keys(&self, edges: &[Edge]) -> impl Fn(u32) -> &'a str {
        |place| self.key(&edges[place as usize])
    }

    #[inline]
    fn text(&self, start: u32, size: u32) -> &'a str {
        let start = start as usize;
        let text =
            start.checked_sub(self.pool.len()).map_or_else(|| &self.pool[start..], |rest| &self.unescaped[rest..]);
        &text[..size as usize]
    }

    fn key(&self, edge: &Edge) -> &'a str {
        let [_, start, size] = words(edge);
        self.text(start, size)
    }

    fn children(&self, first: u32, size: u32) -> &'a [Edge] {
        &self.edges[first as usize..][..size as usize]
    }

    pub fn root(self) -> Value<'a> {
        self.value(self.nodes.len() - 1)
    }

    fn value(self, index: usize) -> Value<'a> {
        let [tag, first, size, low, high] = words(&self.nodes[index]);
        let items = || Items { values: self, edges: self.children(first, size).iter() };
        match tag {
            tag::NULL => Value::Null,
            tag::NO | tag::YES => Value::Bool(tag == tag::YES),
            tag::INT => Value::Int(bits(low, high) as i64),
            tag::DOUBLE => Value::Double(f64::from_bits(bits(low, high))),
            tag::STRING => Value::String(self.text(first, size)),
            tag::LIST => Value::List(items()),
            _ => Value::Record(items()),
        }
    }

    pub fn encoded(self) -> Vec<u8> {
        self.sorted(false).0
    }

    pub(crate) fn sorted(self, last_wins: bool) -> (Vec<u8>, bool) {
        let writer = Writer::new(self.nodes.len(), self.pool.len());
        let mut sorter = Sorter { values: self, last_wins, has_repeated_keys: false, writer };
        sorter.copy(self.nodes.len() - 1);
        (sorter.writer.finish(), sorter.has_repeated_keys)
    }
}

fn bits(low: u32, high: u32) -> u64 {
    u64::from(high) << 32 | u64::from(low)
}

impl<'a> Iterator for Items<'a> {
    type Item = (&'a str, Value<'a>);

    fn next(&mut self) -> Option<Self::Item> {
        let edge = self.edges.next()?;
        Some((self.values.key(edge), self.values.value(words(edge)[0] as usize)))
    }
}

struct Sorter<'a> {
    values: Values<'a>,
    last_wins: bool,
    has_repeated_keys: bool,
    writer: Writer,
}

impl Sorter<'_> {
    fn copy(&mut self, index: usize) {
        let [tag, first, size, low, high] = words(&self.values.nodes[index]);
        match tag {
            tag::STRING => self.writer.string(self.values.text(first, size).as_bytes()),
            tag::LIST => {
                let place = self.writer.open();
                for edge in self.values.children(first, size) {
                    self.copy(words(edge)[0] as usize);
                    self.writer.child([0, 0]);
                }
                self.writer.close(tag, place);
            }
            tag::RECORD => {
                let place = self.writer.open();
                let values = self.values;
                let edges = values.children(first, size);
                if values.are_sorted(edges) {
                    edges.iter().for_each(|edge| self.copy_member(edge, edge));
                } else {
                    let members = sorted(edges.len(), values.keys(edges), self.last_wins);
                    self.has_repeated_keys |= members.len() < edges.len();
                    for member in members {
                        self.copy_member(&edges[member.key as usize], &edges[member.child as usize]);
                    }
                }
                self.writer.close_record(place, |start, size| values.text(start, size).as_bytes());
            }
            _ => self.writer.node(tag, 0, 0, bits(low, high)),
        }
    }

    fn copy_member(&mut self, key: &Edge, child: &Edge) {
        let [_, start, size] = words(key);
        self.copy(words(child)[0] as usize);
        self.writer.child([start, size]);
    }
}
