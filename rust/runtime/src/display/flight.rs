use super::{Affine, Display, Turn};
use crate::{layout::page::PageLayout, model::Frame};
use loom_motion::element_transition::Pose;

#[derive(Clone, Copy, Debug)]
pub struct FlightGroup {
    pub start: u32,
    pub count: u32,
    pub next: usize,
    pub transform: Affine,
    pub opacity: f64,
    pub blur: f64,
}

impl Display {
    pub fn flight_groups(&self) -> &[FlightGroup] {
        &self.flights
    }
}

impl PageLayout {
    pub(super) fn flight_group(&self, e: u32, pose: Pose, frame: Frame, start: u32) -> FlightGroup {
        let scale = self.turned(
            e,
            Turn {
                scale: [pose.scale; 2],
                ..Turn::STILL
            },
            frame,
        );
        let transform = scale.then(Affine::moved(pose.offset.x, pose.offset.y));
        let base = self.effects.get(&e).map_or(0., |fx| fx.blur);
        FlightGroup {
            start,
            count: 0,
            next: 0,
            transform,
            opacity: pose.opacity,
            blur: pose.blur(base, self.limits.blur),
        }
    }
}
