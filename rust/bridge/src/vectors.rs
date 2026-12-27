#![forbid(unsafe_code)]

use loom_vectors::{
    effect_pixels::apply,
    geometry::Transform,
    table::scaling_of_svg,
    text_path::{Cluster, TextPath},
    vector_effect::{VectorEffect, VectorEffectBudget, VectorShadow},
};

pub(crate) fn effect(source: &[u8], numbers: &[f64], output: &mut [u8]) -> bool {
    let Some(([width, height, a, b, c, d, blur, kind], shadows)) = numbers.split_first_chunk()
    else {
        return false;
    };
    let (shadows, rest) = shadows.as_chunks();
    let has = |kind: f64, flag| kind as u32 & flag != 0;
    let shadow = |&[dx, dy, blur, color, kind]: &[f64; 5]| VectorShadow {
        dx: dx as f32,
        dy: dy as f32,
        blur: blur as f32,
        color: color as u32,
        is_inner: has(kind, 1),
        is_solid: has(kind, 2),
        is_cut_out: has(kind, 4),
    };
    let effect = VectorEffect {
        blur: *blur as f32,
        is_linear: has(*kind, 1),
        draws_source: has(*kind, 2),
        shadows: shadows.iter().map(shadow).collect(),
    };
    let mut budget = VectorEffectBudget::new(VectorEffectBudget::WHOLE);
    let is_allowed = rest.is_empty()
        && effect.is_valid()
        && budget.spend(&effect, *width as i64, *height as i64, 0);
    let place = Transform {
        a: *a,
        b: *b,
        c: *c,
        d: *d,
        ..Transform::IDENTITY
    };
    let size = [*width as usize, *height as usize];
    is_allowed && apply(source, output, size, &effect, &place)
}

pub(crate) fn scaling(text: &[u8], output: &mut [u8]) -> bool {
    let scaling = str::from_utf8(text).ok().and_then(scaling_of_svg);
    if let Some(scaling) = scaling {
        output.fill(scaling as u8);
    }
    scaling.is_some()
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub(crate) struct LoomVectorSample {
    point: [f64; 2],
    angle: f64,
    time: f64,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub(crate) struct LoomVectorPlan {
    pub(crate) carried: f64,
    pub(crate) duration: f64,
    pub(crate) state: u32,
}

pub(crate) fn plan(
    path: TextPath,
    clusters: &[Cluster],
    animate: bool,
    carried: f64,
    output: &mut [LoomVectorSample],
) -> Option<LoomVectorPlan> {
    let (places, steps) = output.split_at_mut_checked(clusters.len())?;
    let plan = path.plan(clusters, animate, carried);
    if steps.len() != plan.animation.as_ref().map_or(0, |a| a.steps.len()) {
        return None;
    }
    for (out, place) in places.iter_mut().zip(plan.places) {
        out.point = place.point;
        out.angle = place.angle;
    }
    let mut result = LoomVectorPlan {
        carried: plan.carried,
        ..Default::default()
    };
    if let Some(animation) = plan.animation {
        result.duration = animation.duration;
        for (out, time) in places.iter_mut().zip(animation.offsets) {
            out.time = time;
        }
        let count = (steps.len() - 1) as f64;
        for (i, (out, step)) in steps.iter_mut().zip(animation.steps).enumerate() {
            *out = LoomVectorSample {
                point: step.point,
                angle: step.angle,
                time: i as f64 / count,
            };
        }
    }
    Some(result)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_path_buffer_holds_the_letters_then_the_whole_turn() {
        let path = TextPath {
            rect: loom_vectors::geometry::Rect {
                x: 0.0,
                y: 0.0,
                width: 4.0,
                height: 4.0,
            },
            radius: 0.0,
            offset: 0.0,
            speed: 2.0,
            inset: 0.0,
            copies: 8,
        };
        let letters = [Cluster {
            distance: 0.0,
            copy: 7,
        }];
        let mut output = [LoomVectorSample::default(); 10];
        assert!(plan(path, &letters, true, 0.0, &mut output[..9]).is_none());
        let result = plan(path, &letters, true, 0.0, &mut output).unwrap();
        assert_eq!(result.duration, 8.0);
        assert_eq!((output[0].point[1], output[0].time), (2.0, 7.0));
        assert_eq!((output[1].time, output[9].time), (0.0, 1.0));
    }

    const PLAIN: [f64; 8] = [2.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0, 2.0];
    const SOURCE: [u8; 8] = [10, 20, 30, 40, 0, 0, 0, 0];

    fn ask(numbers: &[f64]) -> Option<[u8; 8]> {
        let mut output = [0; 8];
        effect(&SOURCE, numbers, &mut output).then_some(output)
    }

    #[test]
    fn an_effect_reads_its_numbers() {
        assert_eq!(ask(&PLAIN), Some(SOURCE));
        let shadow = [1.0, 0.0, 0.0, f64::from(0xff00_00ff_u32), 2.0];
        let shown = [10, 20, 30, 40, 0, 0, 255, 255];
        assert_eq!(ask(&[&PLAIN[..], &shadow].concat()), Some(shown));
    }

    #[test]
    fn an_effect_that_swift_never_sends_is_refused() {
        let with = |place, number| {
            let mut numbers = PLAIN;
            numbers[place] = number;
            ask(&numbers)
        };
        for (place, number) in [
            (0, 0.0),
            (0, 3.0),
            (0, f64::NAN),
            (0, f64::INFINITY),
            (1, -1.0),
            (6, -1.0),
            (6, 1e5),
            (6, f64::NAN),
        ] {
            assert_eq!(with(place, number), None, "{place} {number}");
        }
        assert_eq!(ask(&PLAIN[..7]), None);
        assert_eq!(ask(&[&PLAIN[..], &[0.0; 4]].concat()), None);
        assert_eq!(ask(&[&PLAIN[..], &[0.0; 45]].concat()), None);
        assert!(ask(&[&PLAIN[..], &[0.0; 40]].concat()).is_some());
    }

    #[test]
    fn an_effect_on_too_many_pixels_is_refused() {
        let mut large = vec![0; 2048 * 1537 * 4];
        let source = large.clone();
        let mut numbers = PLAIN;
        numbers[..2].copy_from_slice(&[2048.0, 1537.0]);
        assert!(!effect(&source, &numbers, &mut large));
        numbers[1] = 1536.0;
        let length = 2048 * 1536 * 4;
        assert!(effect(&source[..length], &numbers, &mut large[..length]));
    }
}
