use loom_glass::{
    Point, Rect,
    builder::Shape,
    outline,
    plan::Plan,
    sdf::{self, Step},
};

pub(super) fn fit(data: &str, rect: Rect) -> Option<outline::Fit> {
    let path = crate::scene_strokes::path_prefix(data.into())?;
    let mut points = path.points.into_iter().map(|[x, y]| Point::new(f64::from(x as f32), f64::from(y as f32)));
    let mut steps = Vec::with_capacity(path.verbs.len());
    for verb in path.verbs {
        steps.push(match verb {
            0 => Step::Move(points.next()?),
            1 => Step::Line(points.next()?),
            2 => Step::Quad(points.next()?, points.next()?),
            3 => Step::Cubic(points.next()?, points.next()?, points.next()?),
            4 => Step::Close,
            _ => return None,
        });
    }
    outline::fit(&steps, rect, None)
}

pub(super) fn shape(path: outline::Fit, plan: &Plan, dark: bool, scale: f64) -> Option<Shape> {
    let image = sdf::image_rect(path.bounds, dark);
    if !(image.width * scale <= 4096. && image.height * scale <= 4096.) {
        return None;
    }
    let origin = Point::new(plan.canvas[0], plan.canvas[1]);
    Some(Shape::Path(
        outline::outline(&path.steps, path.bounds, image, origin, scale),
        dark,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn closed_outline_is_centered_in_the_layer_and_keeps_its_tail() {
        let target = Rect::new(2., 3., 100., 80.);
        let fitted = fit("M0 0H50V20H30L25 25L20 20H0Z", target).unwrap();
        assert_eq!(fitted.bounds, Rect::new(2., 18., 100., 50.));
        assert!(matches!(fitted.steps.last(), Some(Step::Close)));
        assert!(fit("M0 0", target).is_none());
    }
}
