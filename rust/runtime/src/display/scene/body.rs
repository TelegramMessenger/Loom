use super::{Affine, Frame, Turn};
use loom_physics_2d::math::{PI, V2, normalize, rotation};

#[derive(Clone, Copy)]
pub(super) struct Container {
    origin: [f64; 2],
    scale: f32,
}

impl Container {
    pub(super) fn new(frame: Frame, scale: f32) -> Self {
        Self {
            origin: [frame.x, frame.y],
            scale,
        }
    }

    pub(super) fn pose(
        self,
        frame: Frame,
        turn: Turn,
        base: Affine,
        sample: impl FnOnce(V2, f32) -> Option<loom_physics_2d::math::Transform>,
    ) -> Option<Affine> {
        let x = frame.x + frame.width * 0.5;
        let y = frame.y + frame.height * 0.5;
        let start = V2::new(
            (x - self.origin[0] + turn.offset[0]) as f32,
            (y - self.origin[1] + turn.offset[1]) as f32,
        );
        let position = start / self.scale;
        let angle = turn.angle as f32 * PI / 180.;
        if !angle.is_finite() || !position.x.is_finite() || !position.y.is_finite() {
            return None;
        }
        let (position, q) = sample(position, angle)
            .map_or_else(|| (position, normalize(rotation(angle))), |t| (t.p, t.q));
        let a = f64::from(q.x);
        let b = f64::from(q.y);
        let tx = self.origin[0] + f64::from(position.x) * f64::from(self.scale);
        let ty = self.origin[1] + f64::from(position.y) * f64::from(self.scale);
        Some(base.then(Affine::moved(-x, -y)).then(Affine {
            a,
            b,
            c: -b,
            d: a,
            tx,
            ty,
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn physics_pose_is_local_to_the_container_before_rotation() {
        let frame = Frame {
            x: 12.,
            y: 115.,
            width: 59.,
            height: 17.,
        };
        let container = Container::new(frame, 50.);
        let turn = Turn {
            angle: -3.,
            offset: [90., 37.],
            ..Turn::STILL
        };
        let pose = container
            .pose(frame, turn, Affine::moved(0., 0.), |_, _| None)
            .unwrap();
        let capture = Affine::moved(frame.x, frame.y).then(pose);
        assert_eq!(capture.b as f32, -0.05233596);
        assert_eq!(
            [capture.tx as f32, capture.ty as f32],
            [101.59558, 153.55556]
        );
        for invalid in [f64::NAN, f64::INFINITY, f64::MAX] {
            assert!(
                container
                    .pose(
                        frame,
                        Turn {
                            angle: invalid,
                            ..turn
                        },
                        Affine::moved(0., 0.),
                        |_, _| None
                    )
                    .is_none()
            );
            assert!(
                container
                    .pose(
                        frame,
                        Turn {
                            offset: [invalid, 0.],
                            ..turn
                        },
                        Affine::moved(0., 0.),
                        |_, _| None
                    )
                    .is_none()
            );
        }
    }
}
