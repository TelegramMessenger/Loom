use super::super::TableRange;
use super::{Affine, Batch, Error, RuntimeFrame, host, plain_layers};
use loom_render::runtime::FlightGroup;

pub(super) fn paint(
    batch: &mut Batch<'_>,
    frame: RuntimeFrame<'_>,
    range: TableRange,
    alpha: f64,
    parent: Option<Affine>,
) -> Result<(), Error> {
    let groups = frame.display.flight_groups();
    if groups.is_empty() {
        return plain_layers(batch, frame, range, alpha, parent);
    }
    let end = range.start.checked_add(range.count).ok_or(Error::Index)?;
    let mut emit = |a, b| {
        plain_layers(
            batch,
            frame,
            TableRange {
                start: a,
                count: b - a,
            },
            alpha,
            parent,
        )
    };
    draw(groups, 0, groups.len(), range.start, end, parent, &mut emit)
}

fn draw(
    groups: &[FlightGroup],
    mut index: usize,
    stop: usize,
    mut from: u32,
    end: u32,
    parent: Option<Affine>,
    emit: &mut impl FnMut(u32, u32) -> Result<(), Error>,
) -> Result<(), Error> {
    while index < stop && from < end {
        let group = groups[index];
        if group.start >= end {
            break;
        }
        let last = end.min(group.start + group.count);
        if from < group.start {
            emit(from, group.start)?;
        }
        let first = from.max(group.start);
        if first < last && group.opacity > 0.001 {
            let t = group.transform;
            let mut matrix = Affine {
                a: t.a,
                b: t.b,
                c: t.c,
                d: t.d,
                tx: t.tx,
                ty: t.ty,
            };
            if let Some(p) = parent {
                let d = p.a * p.d - p.b * p.c;
                if d != 0. {
                    let inverse = Affine {
                        a: p.d / d,
                        b: -p.b / d,
                        c: -p.c / d,
                        d: p.a / d,
                        tx: (p.c * p.ty - p.d * p.tx) / d,
                        ty: (p.b * p.tx - p.a * p.ty) / d,
                    };
                    matrix = inverse.then(matrix).then(p);
                }
            }
            let turn = matrix != Affine::IDENTITY || group.opacity < 1.;
            if turn && !host::soft::loom_turn_begin() {
                return Err(Error::Effect);
            }
            if group.blur > 0. {
                host::soft::loom_blur_begin();
            }
            let body = draw(groups, index + 1, group.next, first, last, parent, emit);
            let blurred = group.blur <= 0. || host::soft::loom_blur_end(group.blur as f32);
            let turned = !turn
                || host::soft::loom_turn_end(
                    matrix.a as f32,
                    matrix.b as f32,
                    matrix.c as f32,
                    matrix.d as f32,
                    matrix.tx as f32,
                    matrix.ty as f32,
                    group.opacity as f32,
                );
            body?;
            if !turned || !blurred {
                return Err(Error::Effect);
            }
        }
        from = from.max(last);
        index = group.next;
    }
    if from < end {
        emit(from, end)?;
    }
    Ok(())
}
