use crate::PATTERN_LIMIT;
use crate::category::{LETTER, MARK, NUMBER};
use crate::class::{Class, DIGIT, SPACE, Set, Spans, WORD, is_word};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Assertion {
    Start,
    End,
    Boundary,
    Interior,
}

impl Assertion {
    pub(crate) fn holds(self, text: &[u8], at: usize) -> bool {
        let word = |index: Option<usize>| index.and_then(|index| text.get(index)).is_some_and(|&byte| is_word(byte));
        match self {
            Assertion::Start => at == 0,
            Assertion::End => at == text.len(),
            _ => (word(at.checked_sub(1)) != word(Some(at))) == (self == Assertion::Boundary),
        }
    }
}

#[derive(Debug)]
pub(crate) enum Node {
    Class(usize),
    Assert(Assertion),
    Sequence(Vec<Node>),
    Either(Vec<Node>),
    Repeat(Box<Node>, usize, Option<usize>),
    Group(usize, Box<Node>),
}

impl Node {
    pub(crate) fn can_be_empty(&self) -> bool {
        match self {
            Node::Class(_) => false,
            Node::Assert(_) => true,
            Node::Sequence(nodes) => nodes.iter().all(Node::can_be_empty),
            Node::Either(nodes) => nodes.iter().any(Node::can_be_empty),
            Node::Repeat(body, least, _) => *least == 0 || body.can_be_empty(),
            Node::Group(_, body) => body.can_be_empty(),
        }
    }

    fn rarest<'a>(&self, classes: &'a [Class]) -> Option<&'a Class> {
        match self {
            Node::Class(index) => Some(&classes[*index]).filter(|class| !class.is_wide()),
            Node::Sequence(nodes) => {
                nodes.iter().filter_map(|node| node.rarest(classes)).min_by_key(|class| class.frequency())
            }
            Node::Repeat(body, 1.., _) | Node::Group(_, body) => body.rarest(classes),
            _ => None,
        }
    }

    pub(crate) fn has_empty_loop(&self) -> bool {
        match self {
            Node::Class(_) | Node::Assert(_) => false,
            Node::Sequence(nodes) | Node::Either(nodes) => nodes.iter().any(Node::has_empty_loop),
            Node::Repeat(body, _, most) => most.is_none() && body.can_be_empty() || body.has_empty_loop(),
            Node::Group(_, body) => body.has_empty_loop(),
        }
    }
}

pub(crate) struct Pattern {
    pub(crate) tree: Node,
    pub(crate) classes: Vec<Class>,
    pub(crate) groups: usize,
    pub(crate) expanded: usize,
}

impl Pattern {
    pub(crate) fn parse(source: &str) -> Option<Pattern> {
        if source.len() > PATTERN_LIMIT {
            return None;
        }
        let mut parser = Parser { source, at: 0, classes: Vec::new(), groups: 0, expanded: source.len() };
        let tree = parser.expression(0)?;
        (parser.at == source.len()).then_some(Pattern {
            tree,
            classes: parser.classes,
            groups: parser.groups,
            expanded: parser.expanded,
        })
    }

    pub(crate) fn needed(&self) -> Option<Spans> {
        self.tree.rarest(&self.classes)?.spans
    }
}

struct Parser<'a> {
    source: &'a str,
    at: usize,
    classes: Vec<Class>,
    groups: usize,
    expanded: usize,
}

enum Item {
    Single(char),
    Ranges(&'static [(u32, u32)]),
    Category(u8),
}

fn class(item: Item, inverted: bool) -> Class {
    let mut set = Set::new(inverted);
    item.add(&mut set);
    Class::new(set)
}

impl Item {
    fn add(self, set: &mut Set) {
        match self {
            Item::Single(scalar) => set.add(scalar.into(), scalar.into()),
            Item::Ranges(ranges) => ranges.iter().for_each(|&(low, high)| set.add(low, high)),
            Item::Category(category) => set.categories |= category,
        }
    }
}

impl Parser<'_> {
    fn peek(&self) -> Option<char> {
        self.source[self.at..].chars().next()
    }

    fn next(&mut self) -> Option<char> {
        let scalar = self.peek()?;
        self.at += scalar.len_utf8();
        Some(scalar)
    }

    fn eat(&mut self, scalar: char) -> bool {
        let found = self.peek() == Some(scalar);
        if found {
            self.at += scalar.len_utf8();
        }
        found
    }

    fn expression(&mut self, depth: usize) -> Option<Node> {
        if depth > 16 {
            return None;
        }
        let mut branches = Vec::new();
        loop {
            let mut nodes = Vec::new();
            while !matches!(self.peek(), None | Some(')' | '|')) {
                nodes.push(self.atom(depth)?);
            }
            branches.push(if nodes.len() == 1 { nodes.pop()? } else { Node::Sequence(nodes) });
            if !self.eat('|') {
                return if branches.len() == 1 { branches.pop() } else { Some(Node::Either(branches)) };
            }
        }
    }

    fn atom(&mut self, depth: usize) -> Option<Node> {
        let (start, before) = (self.at, self.expanded);
        let class = match self.next()? {
            '^' => return Some(Node::Assert(Assertion::Start)),
            '$' => return Some(Node::Assert(Assertion::End)),
            '\\' if self.eat('b') => return Some(Node::Assert(Assertion::Boundary)),
            '\\' if self.eat('B') => return Some(Node::Assert(Assertion::Interior)),
            '(' => {
                self.groups += 1;
                let group = self.groups;
                let body = self.expression(depth + 1)?;
                if !self.eat(')') {
                    return None;
                }
                return self.repeated(Node::Group(group, Box::new(body)), start, before);
            }
            '.' => class(Item::Ranges(&[(10, 10), (13, 13)]), true),
            '\\' => self.escape()?,
            '[' => self.class()?,
            ']' | '{' | '}' | '*' | '+' | '?' => return None,
            scalar => class(Item::Single(scalar), false),
        };
        let index = self.classes.iter().position(|other| *other == class).unwrap_or(self.classes.len());
        if index == self.classes.len() {
            self.classes.push(class);
        }
        self.repeated(Node::Class(index), start, before)
    }

    fn repeated(&mut self, node: Node, start: usize, before: usize) -> Option<Node> {
        let end = self.at;
        let (least, most) = match self.peek() {
            Some('?') => (0, Some(1)),
            Some('*') => (0, None),
            Some('+') => (1, None),
            Some('{') => {
                self.at += 1;
                let least = self.count()?;
                let most = if !self.eat(',') {
                    Some(least)
                } else if self.peek() == Some('}') {
                    None
                } else {
                    Some(self.count().filter(|most| *most >= least)?)
                };
                if !self.eat('}') {
                    return None;
                }
                let width = end - start + self.expanded - before;
                let lowered = most.map_or(width * least.max(1) + 1, |most| width * most + most - least);
                self.expanded += lowered.saturating_sub(width + self.at - end);
                if self.expanded > PATTERN_LIMIT {
                    return None;
                }
                return Some(Node::Repeat(Box::new(node), least, most));
            }
            _ => return Some(node),
        };
        self.at += 1;
        Some(Node::Repeat(Box::new(node), least, most))
    }

    fn count(&mut self) -> Option<usize> {
        let start = self.at;
        let mut value = 0;
        while let Some(digit) = self.peek().and_then(|scalar| scalar.to_digit(10)) {
            value = value * 10 + digit as usize;
            if value > PATTERN_LIMIT {
                return None;
            }
            self.at += 1;
        }
        (self.at > start).then_some(value)
    }

    fn class(&mut self) -> Option<Class> {
        let mut set = Set::new(self.eat('^'));
        let start = self.at;
        while self.peek()? != ']' {
            let item = self.item()?;
            let is_range = self.source[self.at..].starts_with('-')
                && !matches!(self.source[self.at + 1..].chars().next(), None | Some(']'));
            if !is_range {
                item.add(&mut set);
                continue;
            }
            self.at += 1;
            match (item, self.item()?) {
                (Item::Single(low), Item::Single(high)) if low <= high => set.add(low.into(), high.into()),
                _ => return None,
            }
        }
        self.at += 1;
        (self.at > start + 1).then(|| Class::new(set))
    }

    fn item(&mut self) -> Option<Item> {
        match self.next()? {
            '\\' => self.escaped(),
            scalar => Some(Item::Single(scalar)),
        }
    }

    fn escape(&mut self) -> Option<Class> {
        let item = match self.peek()? {
            'D' => Item::Ranges(DIGIT),
            'W' => Item::Ranges(WORD),
            'S' => Item::Ranges(SPACE),
            'P' => {
                self.at += 1;
                return Some(class(self.category()?, true));
            }
            _ => return Some(class(self.escaped()?, false)),
        };
        self.at += 1;
        Some(class(item, true))
    }

    fn category(&mut self) -> Option<Item> {
        let category = [("{L}", LETTER), ("{M}", MARK), ("{N}", NUMBER)];
        let (_, category) = category.into_iter().find(|(name, _)| self.source[self.at..].starts_with(name))?;
        self.at += 3;
        Some(Item::Category(category))
    }

    fn escaped(&mut self) -> Option<Item> {
        Some(match self.next()? {
            'd' => Item::Ranges(DIGIT),
            'w' => Item::Ranges(WORD),
            's' => Item::Ranges(SPACE),
            'p' => return self.category(),
            'n' => Item::Single('\n'),
            'r' => Item::Single('\r'),
            't' => Item::Single('\t'),
            scalar if r"\.[](){}|?*+^$-".contains(scalar) => Item::Single(scalar),
            _ => return None,
        })
    }
}
