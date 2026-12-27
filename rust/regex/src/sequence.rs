use crate::class::{Class, after, before, decode, find, scalars};
use crate::pattern::{Assertion, Node, Pattern};
use crate::{MAX_GROUPS, Match};

pub(crate) struct Atom {
    class: Class,
    least: usize,
    most: usize,
}

pub(crate) struct Sequence {
    atoms: Vec<Atom>,
    group: (usize, usize),
    anchored: bool,
    to_end: bool,
    prefix: Vec<u8>,
    anchor: Option<u8>,
}

pub(crate) struct Exhausted;

struct Builder<'a> {
    classes: &'a [Class],
    atoms: Vec<Atom>,
    groups: Vec<(usize, usize, usize)>,
    captures: bool,
    anchored: bool,
    to_end: bool,
}

impl Builder<'_> {
    fn add(&mut self, node: &Node, leading: bool, trailing: bool) -> Option<()> {
        match node {
            Node::Assert(Assertion::Start) if leading && self.atoms.is_empty() => self.anchored = true,
            Node::Assert(Assertion::End) if trailing => self.to_end = true,
            Node::Class(index) => self.atoms.push(Atom { class: self.classes[*index].clone(), least: 1, most: 1 }),
            Node::Repeat(body, least, most) => match **body {
                Node::Class(index) if *most != Some(0) => {
                    self.atoms.push(Atom {
                        class: self.classes[index].clone(),
                        least: *least,
                        most: most.unwrap_or(usize::MAX),
                    });
                }
                _ => return None,
            },
            Node::Sequence(nodes) if !nodes.is_empty() => {
                for (index, child) in nodes.iter().enumerate() {
                    self.add(child, leading && index == 0, trailing && index == nodes.len() - 1)?;
                }
            }
            Node::Group(index, body) => {
                let first = self.atoms.len();
                self.add(body, leading, trailing)?;
                if self.captures && *index <= MAX_GROUPS {
                    if first == self.atoms.len() {
                        return None;
                    }
                    self.groups.push((*index, first, self.atoms.len()));
                }
            }
            _ => return None,
        }
        Some(())
    }
}

impl Sequence {
    pub(crate) fn new(pattern: &Pattern, group: Option<usize>) -> Option<Sequence> {
        let captures = group.is_some();
        let mut builder = Builder {
            classes: &pattern.classes,
            atoms: Vec::new(),
            groups: Vec::new(),
            captures,
            anchored: false,
            to_end: false,
        };
        builder.add(&pattern.tree, true, true)?;
        let Builder { atoms, groups, anchored, to_end, .. } = builder;
        if atoms.iter().all(|atom| atom.least == 0) {
            return None;
        }
        for (index, atom) in atoms.iter().enumerate().filter(|(_, atom)| atom.least != 1 || atom.most != 1) {
            for next in &atoms[index + 1..] {
                if atom.class.meets(&next.class) {
                    return None;
                }
                if next.least >= 1 {
                    break;
                }
            }
        }
        let literal = |atom: &Atom| if atom.least == 1 && atom.most == 1 { atom.class.literal } else { None };
        let prefix: Vec<u8> = atoms.iter().map_while(literal).collect();
        let free = !anchored && prefix.is_empty();
        let anchor =
            atoms.get(1).and_then(literal).filter(|&byte| free && atoms[0].least >= 1 && !atoms[0].class.has(byte));
        if free
            && anchor.is_none()
            && atoms[0].most != usize::MAX
            && atoms[0].most != atoms[0].least
            && atoms[0].most > 32
        {
            return None;
        }
        let wanted = group.unwrap_or(0);
        let whole = (0, 0, atoms.len());
        let &(_, first, last) = groups.iter().chain([&whole]).find(|&&(index, _, _)| index == wanted)?;
        Some(Sequence { atoms, group: (first, last), anchored, to_end, prefix, anchor })
    }

    pub(crate) fn find(&self, text: &[u8], from: usize, budget: &mut usize) -> Result<Option<Match>, Exhausted> {
        if self.anchored {
            return Ok(if from == 0 { self.follow(text, 0, 0, budget).ok() } else { None });
        }
        if let Some(anchor) = self.anchor {
            return self.find_anchor(text, from, anchor, budget);
        }
        let first = &self.atoms[0];
        let mut at = from;
        loop {
            at = match self.prefix.first() {
                Some(_) => match find(text, at, &self.prefix) {
                    Some(at) => at,
                    None => return Ok(None),
                },
                None if first.least == 0 => at,
                None => match self.start(text, at) {
                    Some(at) => at,
                    None => return Ok(None),
                },
            };
            if at >= text.len() {
                return Ok(None);
            }
            match self.follow(text, at, 0, budget) {
                Ok(found) => return Ok(Some(found)),
                Err(_) if *budget == 0 => return Err(Exhausted),
                Err(end) if first.least >= 1 && first.most == usize::MAX => at = end,
                Err(_) => at = after(text, at),
            }
        }
    }

    fn start(&self, text: &[u8], from: usize) -> Option<usize> {
        let class = &self.atoms[0].class;
        let mut at = from;
        if !class.has_set() {
            return text.get(at..)?.iter().position(|&byte| class.has(byte)).map(|index| at + index);
        }
        while at < text.len() {
            if text[at] < 128 {
                if class.has(text[at]) {
                    return Some(at);
                }
                at += 1;
            } else {
                let (scalar, next) = decode(text, at);
                if class.accepts_wide(scalar) {
                    return Some(at);
                }
                at = next;
            }
        }
        None
    }

    fn find_anchor(
        &self,
        text: &[u8],
        from: usize,
        anchor: u8,
        budget: &mut usize,
    ) -> Result<Option<Match>, Exhausted> {
        let first = &self.atoms[0];
        let mut scan = from;
        while scan < text.len() {
            let Some(at) = find(text, scan, &[anchor]) else { return Ok(None) };
            let (mut left, mut count) = (at, 0);
            while left > from && count < first.most {
                *budget = budget.saturating_sub(1);
                if *budget == 0 {
                    return Err(Exhausted);
                }
                let previous = before(text, left);
                if first.class.step(text, previous).is_none() {
                    break;
                }
                left = previous;
                count += 1;
            }
            if count >= first.least {
                if self.atoms.len() == 2 {
                    if !self.to_end || at + 1 == text.len() {
                        let places = [left, at, at + 1];
                        return Ok(Some(Match {
                            start: left,
                            end: at + 1,
                            group: (places[self.group.0], places[self.group.1]),
                        }));
                    }
                } else {
                    match self.follow(text, at + 1, 2, budget) {
                        Ok(mut found) => {
                            match self.group.0 {
                                0 => found.group.0 = left,
                                1 => found.group.0 = at,
                                _ => {}
                            }
                            if self.group.1 == 1 {
                                found.group.1 = at;
                            }
                            found.start = left;
                            return Ok(Some(found));
                        }
                        Err(_) if *budget == 0 => return Err(Exhausted),
                        Err(_) => {}
                    }
                }
            }
            scan = at + 1;
        }
        Ok(None)
    }

    fn follow(&self, text: &[u8], start: usize, from: usize, budget: &mut usize) -> Result<Match, usize> {
        let (mut at, mut first_end, mut work) = (start, start, 0);
        let mut group = (start, start);
        for (index, atom) in self.atoms.iter().enumerate().skip(from) {
            if index == self.group.0 {
                group.0 = at;
            }
            if index == self.group.1 {
                group.1 = at;
            }
            let (next, count, tries) = atom.take(text, at);
            work += 1 + tries;
            at = next;
            if index == from {
                first_end = at;
            }
            if count < atom.least {
                *budget = budget.saturating_sub(work);
                return Err(first_end);
            }
        }
        *budget = budget.saturating_sub(work);
        if self.group.1 == self.atoms.len() {
            group.1 = at;
        }
        if *budget == 0 || self.to_end && at != text.len() {
            Err(first_end)
        } else {
            Ok(Match { start, end: at, group })
        }
    }
}

impl Atom {
    fn take(&self, text: &[u8], at: usize) -> (usize, usize, usize) {
        if self.most == 1 && self.least == 1 {
            return self.class.step(text, at).map_or((at, 0, 0), |next| (next, 1, 0));
        }
        if self.most == usize::MAX {
            let end = self.class.run(text, at);
            let count = if self.class.is_wide() { scalars(&text[at..end]) } else { end - at };
            return (end, count, count + usize::from(end < text.len()));
        }
        let (mut end, mut count) = (at, 0);
        while count < self.most && end < text.len() {
            match self.class.step(text, end) {
                Some(next) => (end, count) = (next, count + 1),
                None => return (end, count, count + 1),
            }
        }
        (end, count, count)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_and_open_runs_use_ten_steps_of_the_work() {
        let (text, pattern) = ("AЖα:Жb!", Pattern::parse(r"^(\p{L}{2,3}):(\p{L}+)!$").unwrap());
        for (group, part) in [text, "AЖα", "Жb"].into_iter().enumerate() {
            let mut budget = 11;
            let found = Sequence::new(&pattern, Some(group)).unwrap().find(text.as_bytes(), 0, &mut budget);
            assert_eq!(found.ok().flatten().and_then(|found| found.part(text)), Some(part));
            assert_eq!(budget, 1);
        }
    }
}
