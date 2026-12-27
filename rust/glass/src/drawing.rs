use crate::Rect;
use crate::builder::{Builder, ContentPixels, Frame, Member, Shape};
use crate::outline::Outline;
use crate::rect_ops::glass_box;
use crate::scene::Element;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EncodeResult {
    Empty,
    Encoded,
    NoProgram,
    Invalid,
}

pub fn encode_result(
    builder: &mut Builder,
    frame: Frame,
    build: impl FnOnce(&mut Builder) -> bool,
    out: &mut Vec<u8>,
) -> EncodeResult {
    builder.reset(frame);
    if !build(builder) {
        return EncodeResult::NoProgram;
    }
    if builder.is_empty() {
        return EncodeResult::Empty;
    }
    match builder.finish() {
        Some(program) if program.encode_into(out) => EncodeResult::Encoded,
        _ => EncodeResult::Invalid,
    }
}

pub struct GroupMember<Path> {
    pub path: Path,
    pub rect: Rect,
    pub rounded: Option<Element>,
}

pub fn shape<Path>(
    path: Option<&Path>,
    rect: Rect,
    dark: bool,
    group: &[GroupMember<Path>],
    smoothness: f64,
    clamp: f64,
    outline: impl Fn(&Path, Rect) -> Option<Outline>,
) -> Option<Shape> {
    if let Some(path) = path {
        return Some(Shape::Path(outline(path, rect)?, dark));
    }
    if group.is_empty() {
        return Some(Shape::Analytic);
    }
    let mut members = Vec::with_capacity(group.len());
    for member in group {
        members.push(match &member.rounded {
            Some(element) => Member::Rounded(element.clone(), glass_box(member.rect)),
            None => Member::Path(outline(&member.path, member.rect)?),
        });
    }
    Some(Shape::Group {
        members,
        rect: glass_box(rect),
        smoothness,
        clamp,
    })
}

impl ContentPixels {}
