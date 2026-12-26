use std::rc::Rc;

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

pub(crate) enum Task {
    Visit(Visit),
    Font(f64),
    Boxed,
    Masked {
        e: usize,
        target: usize,
        space: Transform,
        previous: Option<usize>,
        start: usize,
    },
    Filtered {
        filters: Vec<Filter>,
        groups: Vec<usize>,
        start: usize,
        place: Transform,
    },
    Closing {
        groups: Vec<usize>,
        viewport: (f64, f64),
    },
    Group(Box<Group>),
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
        self.work.push(Task::Visit(Visit {
            e,
            root,
            parent: Rc::new(parent.clone()),
            pending,
            extra,
        }));
        self.run(base)
    }

    fn run(&mut self, base: usize) -> Result<(), Error> {
        let mut failure = None;
        while self.work.len() > base {
            let result = match self.work.pop() {
                Some(Task::Visit(visit)) if failure.is_none() => self.visit(visit),
                Some(Task::Group(mut group))
                    if failure.is_none() && group.next < group.children.len() =>
                {
                    let visit = Visit {
                        e: group.children[group.next],
                        root: false,
                        parent: Rc::clone(&group.style),
                        pending: group.pending,
                        extra: Transform::IDENTITY,
                    };
                    group.next += 1;
                    self.work.push(Task::Group(group));
                    self.visit(visit)
                }
                Some(Task::Visit(_)) | None => Ok(()),
                Some(task) => self.leave(task, failure.is_none()),
            };
            if let Err(error) = result
                && failure.is_none()
            {
                failure = Some(error);
            }
        }
        failure.map_or(Ok(()), Err)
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
            Task::Masked {
                e,
                target,
                space,
                previous,
                start,
            } => {
                let mut result = Ok(());
                if ok {
                    self.masked = None;
                    let mode = self.mask_mode(e);
                    result = self.apply_mask(target, start, space, mode);
                }
                self.masked = previous;
                result
            }
            Task::Filtered {
                filters,
                groups,
                start,
                place,
            } => {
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
            Task::Group(group) => {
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
