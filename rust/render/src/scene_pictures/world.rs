use super::{DocumentScene, NoPhysics, Rest, SceneClock};
use loom_runtime::{
    host::{LibraryCall, LibraryHost, SceneHost},
    model::Value,
    session::Input,
    values::{Error, Result},
};
use loom_scene_3d::GameAnswer;
use std::sync::Mutex;

pub(super) struct World(pub Mutex<Live>);

pub(super) struct Live {
    pub document: DocumentScene,
    pub clock: SceneClock,
    pub size: [f32; 2],
    pub moved: bool,
    pub lively: bool,
}

impl SceneHost for World {
    fn action(&self, name: &str, args: &[Value], values: loom_runtime::values::Values<'_>) {
        if let Ok(mut world) = self.0.lock()
            && world.document.world_action(values, name, args)
        {
            world.moved = true;
            world.lively = true;
        }
    }

    fn advance(&self, now: f64) -> Result<Option<f64>> {
        let mut world = self.0.lock().map_err(|_| Error::PageFault)?;
        let dt = world.clock.tick(now);
        if dt <= 0. || world.document.driver.paused {
            return Ok(None);
        }
        let size = world.size;
        let frame = world
            .document
            .driver
            .frame(dt, size, &[], &mut NoPhysics, &mut Rest);
        let (tick, lively) = (frame.tick, frame.lively);
        world.moved |= world.lively || lively;
        world.lively = lively;
        Ok(tick)
    }
}

impl LibraryHost for World {
    fn resolve(&self, name: &str, args: &[Value], call: &mut LibraryCall<'_, '_>) -> Result<()> {
        if !matches!(
            name,
            "g3d.time"
                | "g3d.position"
                | "g3d.body"
                | "g3d.vehicle"
                | "g3d.velocity"
                | "g3d.hit"
                | "g3d.pick"
                | "g3d.joints"
                | "g3d.clips"
                | "g3d.navNearest"
                | "g3d.navPath"
        ) {
            return Ok(());
        }
        let mut world = self.0.lock().map_err(|_| Error::PageFault)?;
        match world.document.world_query(call.values(), name, args) {
            Some(GameAnswer::Vehicle {
                speed,
                wheels,
                contacts,
                steer,
            }) => call.answer(Input::Record(&[
                ("speed", Input::Double(speed)),
                ("wheels", Input::Int(wheels as i64)),
                ("contacts", Input::Int(contacts as i64)),
                ("steer", Input::Double(steer)),
            ])),
            Some(GameAnswer::Body(b)) => {
                let number = |n| Input::Double(f64::from(n));
                call.answer(Input::Record(&[
                    ("position", Input::List(&b.position.map(number))),
                    ("center", Input::List(&b.center.map(number))),
                    ("rotation", Input::List(&b.rotation.map(number))),
                    ("velocity", Input::List(&b.velocity.map(number))),
                    ("spin", Input::List(&b.spin.map(number))),
                    ("forward", Input::List(&b.forward.map(number))),
                    ("up", Input::List(&b.up.map(number))),
                    ("right", Input::List(&b.right.map(number))),
                    ("mass", number(b.mass)),
                    ("awake", Input::Bool(b.awake)),
                ]))
            }
            Some(GameAnswer::Path(path)) => {
                let points: Vec<_> = path.into_iter().map(|p| p.map(Input::Double)).collect();
                let items: Vec<_> = points.iter().map(|p| Input::List(p)).collect();
                call.answer(Input::List(&items))
            }
            Some(GameAnswer::Point(point)) => call.answer(Input::List(&point.map(Input::Double))),
            Some(GameAnswer::Time(time)) => call.answer(Input::Double(time)),
            Some(GameAnswer::Node(node)) => call.answer(Input::Text(&node)),
            Some(GameAnswer::Names(names)) => call.answer(Input::List(
                &names.iter().map(|v| Input::Text(v)).collect::<Vec<_>>(),
            )),
            Some(GameAnswer::Pick {
                id,
                point: [x, y, z],
            }) => call.answer(Input::Record(&[
                ("id", Input::Text(&id)),
                ("x", Input::Double(x)),
                ("y", Input::Double(y)),
                ("z", Input::Double(z)),
            ])),
            _ => call.answer(Input::Null),
        }
    }
}
