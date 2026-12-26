use crate::activity;
use gpui::{Bounds, DisplayId, Pixels, PlatformDisplay, Point, px, size};
use std::time::Duration;
use uuid::Uuid;

#[derive(Debug)]
pub struct AndroidDisplay;

impl PlatformDisplay for AndroidDisplay {
    fn id(&self) -> DisplayId {
        DisplayId::new(1)
    }

    fn uuid(&self) -> anyhow::Result<Uuid> {
        Ok(Uuid::from_u128(1))
    }

    fn bounds(&self) -> Bounds<Pixels> {
        let config = activity::app().config();
        let side = |points: Option<i32>, usual: f32| px(points.map_or(usual, |points| points as f32));
        Bounds::new(Point::default(), size(side(config.screen_width_dp(), 411.), side(config.screen_height_dp(), 891.)))
    }

    fn refresh_interval(&self) -> Option<Duration> {
        Some(activity::surroundings().refresh_interval())
    }
}
