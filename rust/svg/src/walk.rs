use std::cell::Cell;
use std::ops::{Deref, DerefMut};
use std::rc::Rc;
use std::thread::LocalKey;

use crate::Error;
use crate::build::Builder;
use crate::filters::Filter;
use crate::geometry::{Rect, Transform};
use crate::style::Style;

pub(crate) struct Visit {
    pub e: usize,
    pub root: bool,
    pub parent: Rc<Style>,
    pub pending: Transform,
    pub extra: Transform,
}

pub(crate) struct Masked {
    pub e: usize,
    pub target: usize,
    pub space: Transform,
    pub previous: Option<usize>,
    pub start: usize,
}

pub(crate) struct Filtered {
    pub filters: Vec<Filter>,
    pub groups: Vec<usize>,
    pub start: usize,
    pub place: Transform,
}

pub(crate) enum Task {
    Visit(Box<Visit>),
    Font(f64),
    Boxed,
    Masked(Box<Masked>),
    Filtered(Box<Filtered>),
    Closing {
        groups: Vec<usize>,
        viewport: (f64, f64),
    },
    Group,
}

pub(crate) struct Group {
    pub index: Option<usize>,
    pub start: usize,
    pub visible: Option<(Rect, Transform)>,
    pub children: Vec<usize>,
    pub next: usize,
    pub style: Rc<Style>,
    pub pending: Transform,
}

impl<'a> Builder<'a> {
    pub fn element(
        &mut self,
        e: usize,
        root: bool,
        parent: &Style,
        pending: Transform,
        extra: Transform,
    ) -> Result<(), Error> {
        let base = self.work.len();
        let first = self.visit(e, root, parent, pending, extra).err();
        self.run(base, first)
    }

    fn run(&mut self, base: usize, mut failure: Option<Error>) -> Result<(), Error> {
        while self.work.len() > base {
            let result = match self.work.last() {
                Some(Task::Group)
                    if failure.is_none()
                        && self
                            .groups
                            .last()
                            .is_some_and(|g| g.next < g.children.len()) =>
                {
                    self.next_child()
                }
                _ => match self.work.pop() {
                    Some(Task::Visit(visit)) if failure.is_none() => self.visit(
                        visit.e,
                        visit.root,
                        &visit.parent,
                        visit.pending,
                        visit.extra,
                    ),
                    Some(Task::Visit(_)) | None => Ok(()),
                    Some(task) => self.leave(task, failure.is_none()),
                },
            };
            if let Err(error) = result
                && failure.is_none()
            {
                failure = Some(error);
            }
        }
        failure.map_or(Ok(()), Err)
    }

    fn next_child(&mut self) -> Result<(), Error> {
        let Some(group) = self.groups.last_mut() else {
            return Ok(());
        };
        let child = group.children[group.next];
        group.next += 1;
        let (parent, pending) = (Rc::clone(&group.style), group.pending);
        self.visit(child, false, &parent, pending, Transform::IDENTITY)
    }

    fn leave(&mut self, task: Task, ok: bool) -> Result<(), Error> {
        match task {
            Task::Visit(_) => Ok(()),
            Task::Font(size) => {
                self.font_size = size;
                Ok(())
            }
            Task::Boxed => {
                self.box_clip_depth -= 1;
                Ok(())
            }
            Task::Masked(masked) => {
                let Masked {
                    e,
                    target,
                    space,
                    previous,
                    start,
                } = *masked;
                let mut result = Ok(());
                if ok {
                    self.masked = None;
                    let mode = self.mask_mode(e);
                    result = self.apply_mask(target, start, space, mode);
                }
                self.masked = previous;
                result
            }
            Task::Filtered(filtered) => {
                let Filtered {
                    filters,
                    groups,
                    start,
                    place,
                } = *filtered;
                let mut result = Ok(());
                if ok {
                    self.filtered = None;
                    result = filters.iter().try_for_each(|filter| {
                        if self.c.nodes.len() > start {
                            self.apply_filter(filter, start, place)
                        } else {
                            Ok(())
                        }
                    });
                }
                for &group in groups.iter().rev() {
                    self.close_group(group);
                }
                result
            }
            Task::Closing { groups, viewport } => {
                for &group in groups.iter().rev() {
                    self.close_group(group);
                }
                self.viewport = viewport;
                Ok(())
            }
            Task::Group => {
                let Some(group) = self.groups.pop() else {
                    return Ok(());
                };
                if !ok {
                    return Ok(());
                }
                if let Some(index) = group.index {
                    self.close_group(index);
                }
                match group.visible {
                    Some((visible, t)) => self.clip_contents(group.start, visible, t),
                    None => Ok(()),
                }
            }
        }
    }
}

const KEPT: usize = 256;

thread_local! {
    static WORK: Cell<Vec<Task>> = const { Cell::new(Vec::new()) };
    static GROUPS: Cell<Vec<Group>> = const { Cell::new(Vec::new()) };
}

pub(crate) struct Stack<T: 'static> {
    items: Vec<T>,
    home: &'static LocalKey<Cell<Vec<T>>>,
}

impl<T: 'static> Stack<T> {
    fn take(home: &'static LocalKey<Cell<Vec<T>>>) -> Self {
        Self {
            items: home.take(),
            home,
        }
    }
}

impl Stack<Task> {
    pub fn work() -> Self {
        Self::take(&WORK)
    }
}

impl Stack<Group> {
    pub fn groups() -> Self {
        Self::take(&GROUPS)
    }
}

impl<T: 'static> Deref for Stack<T> {
    type Target = Vec<T>;

    fn deref(&self) -> &Vec<T> {
        &self.items
    }
}

impl<T: 'static> DerefMut for Stack<T> {
    fn deref_mut(&mut self) -> &mut Vec<T> {
        &mut self.items
    }
}

impl<T: 'static> Drop for Stack<T> {
    fn drop(&mut self) {
        self.items.clear();
        if self.items.capacity() <= KEPT {
            self.home.set(std::mem::take(&mut self.items));
        }
    }
}
