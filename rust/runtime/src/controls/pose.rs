use super::{Point, batch::Target, hit::ProjectivePose};
use crate::{
    display::Pose,
    layout::{box_model::Insets, tree::Kind},
    model::{Frame, Value},
    session::EvaluatedProperty,
    values::{Result, Values},
};
use loom_motion::transforms::Matrix;

fn anchor(values: Values<'_>, value: Value, rtl: bool) -> Result<Point> {
    let mut p = Point { x: 0.5, y: 0.5 };
    match value {
        Value::Record(id) => {
            let (keys, items) = values.record(id)?;
            for (&key, &item) in keys.iter().zip(items) {
                let Some(v) = values.double(item).filter(|v| !v.is_nan()) else {
                    continue;
                };
                let value = v.clamp(-1e7, 1e7);
                match values.string(key)? {
                    "x" => p.x = value,
                    "y" => p.y = value,
                    _ => (),
                }
            }
        }
        Value::String(id) => {
            let start = if rtl { 1. } else { 0. };
            let edge = values.string(id)?;
            p.x = match edge {
                "leading" | "topLeading" | "bottomLeading" => start,
                "trailing" | "topTrailing" | "bottomTrailing" => 1. - start,
                _ => 0.5,
            };
            p.y = match edge {
                "top" | "topLeading" | "topTrailing" => 0.,
                "bottom" | "bottomLeading" | "bottomTrailing" => 1.,
                _ => 0.5,
            };
        }
        _ => (),
    }
    Ok(p)
}

pub(super) fn project(
    values: Values<'_>,
    props: &[EvaluatedProperty],
    target: &Target,
    kind: Kind,
    mut frame: Frame,
    padding: Insets,
    pose: Pose,
) -> Result<ProjectivePose> {
    let read = |key| {
        props
            .iter()
            .find(|p| p.key == key)
            .map_or(Value::Null, |p| p.value)
    };
    let center = if target.is_scroll_control {
        Point { x: 0.5, y: 0.5 }
    } else {
        anchor(values, read(85), target.rtl)?
    };
    let insets = match kind {
        Kind::Divider
        | Kind::Image
        | Kind::Spinner
        | Kind::Svg
        | Kind::Media
        | Kind::Segments
        | Kind::Toggle
        | Kind::Progress
        | Kind::ColorPicker => true,
        Kind::Slider => {
            !target.control.vertical
                && (values.double(read(119)).is_none() || read(169) == Value::Null)
        }
        _ => false,
    };
    if insets && !values.truth(read(258))? {
        frame.x += padding.leading;
        frame.y += padding.top;
        frame.width = (frame.width - padding.horizontal()).max(0.);
        frame.height = (frame.height - padding.vertical()).max(0.);
    }
    Ok(matrix(
        pose,
        Point {
            x: frame.x + frame.width * center.x,
            y: frame.y + frame.height * center.y,
        },
    ))
}

pub(super) fn cube_side(matrix: Option<Matrix>, frame: Frame) -> ProjectivePose {
    let m = matrix.map_or([0.; 16], |matrix| matrix.0);
    ProjectivePose {
        center: Point { x: frame.x + frame.width / 2., y: frame.y + frame.height / 2. },
        xx: m[0],
        xy: m[1],
        xw: m[3],
        yx: m[4],
        yy: m[5],
        yw: m[7],
        tx: m[12],
        ty: m[13],
        tw: m[15],
    }
}

fn matrix(pose: Pose, center: Point) -> ProjectivePose {
    let angle = pose.rotation * std::f64::consts::PI / 180.;
    let x = pose.scale[0] * pose.scale[1];
    let y = pose.scale[0] * pose.scale[2];
    ProjectivePose {
        center,
        xx: x * angle.cos(),
        xy: y * angle.sin(),
        xw: 0.,
        yx: -x * angle.sin(),
        yy: y * angle.cos(),
        yw: 0.,
        tx: pose.offset[0],
        ty: pose.offset[1],
        tw: 1.,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::controls::{
        Point,
        hit::{Hit, HitEdge, HitNode, HitTree, HitWalk},
    };
    use crate::model::TableRange;

    #[test]
    fn transformed_child_outside_bounds_requires_an_unclipped_path() {
        let frame = Frame {
            x: 0.,
            y: 0.,
            width: 20.,
            height: 20.,
        };
        let mut nodes = [
            HitNode {
                frame,
                children: TableRange { start: 0, count: 1 },
                moved_child: true,
                escapes_frame: true,
                ..Default::default()
            },
            HitNode {
                frame,
                parent: Some(0),
                pose: Some(0),
                ..Default::default()
            },
        ];
        let poses = [matrix(
            Pose {
                offset: [40., 0.],
                scale: [1., 2., 0.5],
                rotation: 90.,
                flips: false,
            },
            Point { x: 10., y: 10. },
        )];
        let mut tree = HitTree {
            nodes: &mut nodes,
            edges: &[HitEdge {
                child: 1,
                pinned_shift: None,
            }],
            poses: &poses,
            lazy: &[],
            offsets: &[],
            grid_starts: &[],
            row_edges: &[],
            content_poses: &[],
        };
        let mut walk = HitWalk::default();
        let point = Point { x: 58., y: 12. };
        let expected = Point { x: 14., y: 6. };
        let Hit {
            instance,
            point: local,
        } = walk.first(&tree, 0, point, |_| true).unwrap();
        assert_eq!(instance, 1);
        assert_eq!(local, expected);
        assert_eq!(walk.local_point(&tree, 0, 1, point), Some(expected));
        tree.nodes[0].escapes_frame = false;
        assert!(walk.first(&tree, 0, point, |_| true).is_none());
        tree.nodes[0].escapes_frame = true;
        let singular = [matrix(
            Pose {
                scale: [0.; 3],
                ..Default::default()
            },
            Point::default(),
        )];
        tree.poses = &singular;
        assert!(walk.first(&tree, 0, point, |_| true).is_none());
    }
}
