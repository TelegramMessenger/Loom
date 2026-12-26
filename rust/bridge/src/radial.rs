#![forbid(unsafe_code)]

use loom_motion::{Frame, Glyph, RadialProgress, RadialState};

pub(crate) fn change(
    kind: u32,
    [time, glyph, progress]: [f64; 3],
    flags: u32,
    model: &mut [f64],
) -> Option<()> {
    let numbers: &mut [f64; RadialProgress::NUMBERS] = model.try_into().ok()?;
    let mut model = if kind == 0 {
        RadialProgress::default()
    } else {
        RadialProgress::from_numbers(numbers)?
    };
    let has = |flag: u32| flags & flag != 0;
    match kind {
        0 => {}
        1 => model.advance(time),
        2 => {
            let state = RadialState {
                glyph: Glyph::from_number(glyph)?,
                progress,
                force: has(1),
            };
            model.set(state, has(2), time, has(4));
        }
        _ => return None,
    }
    *numbers = model.numbers();
    Some(())
}

pub(crate) fn frames(kind: u32, time: f64, model: &[f64], output: &mut [f64]) -> Option<()> {
    let mut model = RadialProgress::from_numbers(model.try_into().ok()?)?;
    let (places, []) = output.as_chunks_mut::<{ Frame::NUMBERS }>() else {
        return None;
    };
    match (kind, places) {
        (0, [place]) => *place = Frame::new(&model, time).numbers(),
        (1, [place]) => {
            model.advance(time);
            *place = Frame::new(&model, time).numbers();
        }
        (2, places) => {
            let frames = model.frames(time);
            for (place, frame) in places
                .get_mut(..frames.len())?
                .iter_mut()
                .zip(frames.iter())
            {
                *place = frame.numbers();
            }
        }
        _ => return None,
    }
    Some(())
}
