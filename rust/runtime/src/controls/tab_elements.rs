use crate::{
    layout::tree::{Kind, NIL},
    model::Value,
    session::Session,
    values::{Error, Result, Values},
};

struct Node {
    first: u32,
    next: u32,
    id: Value,
    hidden: bool,
    locked: bool,
    busy: bool,
    ignored: bool,
    segments: bool,
}
#[derive(Default)]
pub struct Elements {
    nodes: Vec<Node>,
    stack: Vec<u32>,
    pub group: Option<u32>,
    pub container: Option<u32>,
    pub items: Vec<u32>,
    pub icons: Vec<u32>,
    pub has_segments: bool,
    pub locked: bool,
}
fn walk(
    nodes: &[Node],
    stack: &mut Vec<u32>,
    root: u32,
    mut visit: impl FnMut(u32, &Node) -> Result<bool>,
) -> Result<()> {
    stack.clear();
    let mut at = nodes[root as usize].first;
    while at != NIL {
        let node = &nodes[at as usize];
        if visit(at, node)? && node.first != NIL {
            if node.next != NIL {
                stack.push(node.next)
            }
            at = node.first
        } else if node.next != NIL {
            at = node.next
        } else {
            at = stack.pop().unwrap_or(NIL)
        }
    }
    Ok(())
}
impl Elements {
    pub fn sync(&mut self, session: &Session<'_>, name: &str) -> Result<bool> {
        self.group = None;
        self.container = None;
        self.items.clear();
        self.icons.clear();
        self.nodes.clear();
        self.has_segments = false;
        self.locked = false;
        let values = session.values();
        let instances = session.instances();
        if instances.is_empty() {
            return Ok(false);
        }
        for i in instances {
            let mut node = Node {
                first: NIL,
                next: NIL,
                id: Value::Null,
                hidden: false,
                locked: false,
                busy: false,
                ignored: false,
                segments: i.kind == Kind::Segments as u8,
            };
            for p in i
                .properties
                .slice(session.properties())
                .ok_or(Error::InvalidReference)?
            {
                match p.key {
                    41 => node.hidden = values.truth(p.value)?,
                    48 => node.id = p.value,
                    58 => node.locked = values.truth(p.value)?,
                    259 => node.busy = values.truth(p.value)?,
                    69 => {
                        node.ignored =
                            matches!(p.value,Value::String(id) if values.string(id)?=="none")
                    }
                    _ => (),
                }
            }
            self.nodes.push(node)
        }
        for (i, node) in instances.iter().enumerate().skip(1).rev() {
            let parent = node
                .parent
                .filter(|&p| (p as usize) < i)
                .ok_or(Error::InvalidReference)?;
            let next = self.nodes[parent as usize].first;
            self.nodes[i].next = next;
            self.nodes[parent as usize].first = i as u32;
        }
        let id = |n: &Node| match n.id {
            Value::String(s) => values.string(s),
            _ => Ok(""),
        };
        let mut found = None;
        walk(&self.nodes, &mut self.stack, 0, |i, n| {
            if found.is_none() && id(n)? == name {
                found = Some(i)
            }
            Ok(found.is_none())
        })?;
        let Some(group) = found.filter(|&i| !self.nodes[i as usize].hidden) else {
            return Ok(false);
        };
        self.group = Some(group);
        self.locked = self.nodes[group as usize].locked;
        let mut above = Some(group);
        while let Some(at) = above {
            self.locked |= self.nodes[at as usize].busy;
            above = instances[at as usize].parent;
        }
        walk(&self.nodes, &mut self.stack, group, |i, n| {
            self.has_segments |= n.segments;
            if self.container.is_none() && id(n)?.strip_prefix(name) == Some(".items") {
                self.container = Some(i)
            }
            Ok(true)
        })?;
        let container = *self.container.get_or_insert(group);
        walk(&self.nodes, &mut self.stack, container, |i, n| {
            let item = id(n)?
                .strip_prefix(name)
                .is_some_and(|s| s.starts_with(".item."));
            if item {
                self.items.push(i)
            }
            Ok(!item)
        })?;
        for &item in &self.items {
            walk(&self.nodes, &mut self.stack, item, |i, n| {
                let icon = id(n)?
                    .strip_prefix(name)
                    .is_some_and(|s| s.starts_with(".icon."));
                if icon {
                    self.icons.push(i)
                }
                Ok(!icon)
            })?;
        }
        Ok(true)
    }
    pub fn id<'a>(&self, values: Values<'a>, instance: u32) -> Result<&'a str> {
        match self.nodes[instance as usize].id {
            Value::String(id) => values.string(id),
            _ => Ok(""),
        }
    }
    pub fn exposed(
        &mut self,
        mut chosen: impl FnMut(u32) -> bool,
        mut exposes: impl FnMut(u32) -> bool,
        out: &mut Vec<u32>,
    ) -> Result<()> {
        out.clear();
        let Some(group) = self.group else {
            return Ok(());
        };
        walk(&self.nodes, &mut self.stack, group, |i, n| {
            if !chosen(i) || n.hidden || n.ignored {
                return Ok(false);
            }
            if exposes(i) {
                out.push(i);
                Ok(false)
            } else {
                Ok(true)
            }
        })
    }
}
