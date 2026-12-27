use super::{Frame, InstanceId, Map};
use crate::display::effects::Fields;
use crate::model::{Trust, Value};
use crate::values::Result;
use loom_game::FixedClock;
use loom_physics_2d::{
    admission::WorldDef,
    geometry::Geometry,
    joints::{JointDef, JointType},
    math::{PI, Transform, V2},
    types::{BodyDef, BodyType, ShapeDef},
    world::World,
};

fn number(f: &Fields<'_>, name: &str, fallback: f32, low: f32, high: f32) -> Result<f32> {
    Ok(f.input(name)?
        .double()
        .filter(|v| v.is_finite())
        .map_or(fallback, |v| (v as f32).clamp(low, high)))
}

fn pair(f: &Fields<'_>, name: &str, fallback: V2, limit: f32) -> Result<V2> {
    Ok(f.point(name)?.map_or(fallback, |[x, y]| {
        V2::new(
            (x as f32).clamp(-limit, limit),
            (y as f32).clamp(-limit, limit),
        )
    }))
}

fn flag(f: &Fields<'_>, name: &str, fallback: bool) -> Result<bool> {
    f.find(name)?.map_or(Ok(fallback), |v| f.values.truth(v))
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(in crate::display) struct Config {
    pub scale: f32,
    gravity: V2,
    bounds: bool,
    paused: bool,
    hz: i64,
    substeps: i32,
    time_scale: f64,
    tick_hz: f64,
    limit: usize,
}

impl Config {
    pub(in crate::display) fn read(f: &Fields<'_>) -> Result<Self> {
        Ok(Self {
            scale: f
                .length("scale")?
                .filter(|s| (1.0..=1000.0).contains(s))
                .unwrap_or(50.) as f32,
            gravity: pair(f, "gravity", V2::new(0., 1500.), 1e6)?,
            bounds: flag(f, "bounds", true)?,
            paused: flag(f, "paused", false)?,
            hz: number(f, "hz", 120., 30., 240.)?.round() as i64,
            substeps: number(f, "substeps", 4., 1., 8.)? as i32,
            tick_hz: f.input("tickHz")?.double().unwrap_or(60.),
            time_scale: f
                .input("timeScale")?
                .double()
                .filter(|v| v.is_finite())
                .unwrap_or(1.)
                .clamp(0., 8.),
            limit: number(f, "maxBodies", 4000., 0., 4000.)? as usize,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(in crate::display) struct Spring {
    hertz: f32,
    damping: f32,
    length: f32,
    anchor: Option<V2>,
}

impl Spring {
    pub(in crate::display) fn read(fields: &Fields<'_>) -> Result<Option<Self>> {
        let mut f = Fields {
            values: fields.values,
            record: fields.record,
        };
        if let Value::List(items) = f.record {
            let [single] = f.values.list(items)? else {
                return Ok(None);
            };
            f.record = *single;
        }
        if !matches!(f.record, Value::Record(_))
            || f.input("kind")?.text().unwrap_or("spring") != "spring"
            || f.find("to")?.is_some()
            || f.find("at")?.is_some()
            || f.find("anchorId")?.is_some()
        {
            return Ok(None);
        }
        Ok(Some(Self {
            hertz: number(&f, "hertz", 4., 0., 120.)?,
            damping: number(&f, "damping", 0.5, 0., 100.)?,
            length: number(&f, "length", 0., 0., 1e6)?,
            anchor: f.point("anchor")?.map(|[x, y]| V2::new(x as f32, y as f32)),
        }))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(in crate::display) struct Body {
    kind: BodyType,
    circle: bool,
    radius: Option<f32>,
    velocity: V2,
    spin: f32,
    linear: f32,
    angular: f32,
    fixed: bool,
    gravity: f32,
    density: f32,
    friction: f32,
    restitution: f32,
    sensor: bool,
    collide: bool,
}

impl Body {
    pub(in crate::display) fn read(f: &Fields<'_>, circle: bool) -> Result<Self> {
        let name = f.input("type")?;
        let kind = match name.text() {
            Some("static" | "sensor") => BodyType::Static,
            Some("kinematic" | "platformer") => BodyType::Kinematic,
            _ => BodyType::Dynamic,
        };
        let (density, friction, restitution) = match f.input("material")?.text() {
            Some("rubber") => (1.1, 0.85, 0.78),
            Some("ice") => (0.92, 0.025, 0.08),
            Some("wood") => (0.65, 0.55, 0.22),
            Some("metal") => (7.8, 0.35, 0.15),
            Some("jelly") => (1., 0.75, 0.05),
            _ => (1., 0.6, 0.),
        };
        let shape = f.input("shape")?;
        Ok(Self {
            kind,
            circle: shape.text().map_or(circle, |s| s == "circle"),
            radius: match shape.text() {
                Some("box") => Some(0.),
                _ => f.length("radius")?.map(|v| v.max(0.) as f32),
            },
            velocity: pair(f, "velocity", V2::ZERO, 20000.)?,
            spin: number(f, "spin", 0., -7200., 7200.)? * PI / 180.,
            linear: number(f, "linearDamping", 0., 0., 1000.)?,
            angular: number(f, "angularDamping", 0.05, 0., 1000.)?,
            fixed: flag(f, "fixedRotation", false)?,
            gravity: number(f, "gravityScale", 1., -100., 100.)?,
            density: number(f, "density", density, 0.001, 1000.)?,
            friction: number(f, "friction", friction, 0., 10.)?,
            restitution: number(f, "restitution", restitution, 0., 1.5)?,
            sensor: name.text() == Some("sensor") || flag(f, "sensor", false)?,
            collide: flag(f, "collide", true)?,
        })
    }
}

#[derive(Default)]
pub(super) struct Simulations {
    worlds: Map<InstanceId, Box<Simulation>>,
    first: Option<InstanceId>,
    primary: Option<InstanceId>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PhysicsTicks {
    pub time: f64,
    pub interval: f64,
    pub count: usize,
}

impl super::Scene {
    pub fn physics_ticks(&self, now: f64) -> Option<PhysicsTicks> {
        let sim = self.simulations.worlds.get(&self.simulations.primary?)?;
        Some(sim.ticks(now))
    }
}

struct Simulation {
    config: Config,
    size: [f64; 2],
    world: World,
    clock: FixedClock,
    tick_every: i64,
    time: f64,
    members: Map<InstanceId, Member>,
    drawn: bool,
    joints: usize,
    joint_limit: usize,
    limit: usize,
}

struct Member {
    joined: bool,
    id: i32,
    drawn: bool,
    body: Body,
    size: [f64; 2],
    spring: Option<Spring>,
}

impl Simulations {
    pub(super) fn begin(
        &mut self,
        id: InstanceId,
        frame: Frame,
        config: Config,
        trust: Trust,
        time: f64,
    ) {
        if !time.is_finite() || self.worlds.len() >= 16 && !self.worlds.contains_key(&id) {
            return;
        }
        let size = [frame.width, frame.height];
        self.first.get_or_insert(id);
        let sim = self
            .worlds
            .entry(id)
            .or_insert_with(|| Box::new(Simulation::new(config, size, trust, time)));
        if sim.config != config || sim.size != size || time < sim.time {
            **sim = Simulation::new(config, size, trust, time);
        }
        sim.drawn = true;
        if !config.paused && time > sim.time {
            let due = sim.clock.advance(time - sim.time);
            for _ in 0..due {
                sim.world.step(sim.clock.dt() as f32, config.substeps);
            }
        }
        sim.time = time;
    }

    pub(super) fn place(
        &mut self,
        world: InstanceId,
        id: InstanceId,
        body: Body,
        spring: Option<Spring>,
        frame: Frame,
        position: V2,
        angle: f32,
    ) -> Option<Transform> {
        let sim = self.worlds.get_mut(&world)?;
        let size = [frame.width, frame.height];
        if sim
            .members
            .get(&id)
            .is_some_and(|m| m.body != body || m.size != size || m.spring != spring)
        {
            sim.remove(id);
        }
        if !sim.members.contains_key(&id) {
            let (index, joined) = sim.add(body, spring, frame, position, angle)?;
            sim.members.insert(
                id,
                Member {
                    joined,
                    id: index,
                    drawn: true,
                    body,
                    size,
                    spring,
                },
            );
        }
        let member = sim.members.get_mut(&id)?;
        member.drawn = true;
        if body.kind != BodyType::Dynamic && sim.world.position(member.id) != position {
            sim.world.set_transform(member.id, position, angle);
        }
        Some(
            sim.world
                .interpolated_transform(member.id, sim.clock.alpha()),
        )
    }

    pub(super) fn finish(&mut self) -> bool {
        let mut moving = false;
        self.primary = self.first.take();
        self.worlds.retain(|_, sim| {
            if !std::mem::take(&mut sim.drawn) {
                return false;
            }
            let mut removed = Vec::new();
            for (&id, m) in &mut sim.members {
                if !std::mem::take(&mut m.drawn) {
                    removed.push(id)
                }
            }
            for id in removed {
                sim.remove(id)
            }
            moving |= !sim.config.paused
                && sim.config.time_scale > 0.
                && sim.world.awake_body_count() > 0;
            true
        });
        moving
    }
}

impl Simulation {
    fn ticks(&self, now: f64) -> PhysicsTicks {
        let mut clock = self.clock.clone();
        let due = if self.config.paused || !now.is_finite() || now <= self.time {
            0
        } else {
            clock.advance(now - self.time)
        };
        PhysicsTicks {
            time: (clock.time() * 10_000.).round() / 10_000.,
            interval: self.tick_every as f64 / clock.hz() as f64,
            count: (clock.steps() - due..clock.steps())
                .filter(|tick| tick % self.tick_every == 0)
                .count(),
        }
    }

    fn new(config: Config, size: [f64; 2], trust: Trust, time: f64) -> Self {
        let (limit, joint_limit) = match trust {
            Trust::Untrusted => (200, 100),
            Trust::User => (1000, 1000),
            Trust::App => (4000, 4000),
        };
        let speed = if trust == Trust::Untrusted {
            config.time_scale.min(1.)
        } else {
            config.time_scale
        };
        let mut clock = FixedClock::new(config.hz, (4 * speed.ceil().max(1.) as i64).min(16));
        clock.set_time_scale(speed);
        let mut world = World::new(WorldDef {
            gravity: config.gravity / config.scale,
            max_bodies: limit + 2,
            enable_continuous: false,
            ..WorldDef::default()
        });
        if config.bounds && size[0] > 0. && size[1] > 0. {
            let w = size[0] as f32 / config.scale;
            let h = size[1] as f32 / config.scale;
            let id = world.create_body(&BodyDef::new(BodyType::Static, V2::ZERO));
            if world.is_valid(id) {
                for (x, y, hw, hh) in [
                    (w / 2., h + 1., w / 2. + 2., 1.),
                    (w / 2., -1., w / 2. + 2., 1.),
                    (-1., h / 2., 1., h / 2. + 2.),
                    (w + 1., h / 2., 1., h / 2. + 2.),
                ] {
                    world.add_shape(
                        id,
                        &Geometry::Box {
                            half_width: hw,
                            half_height: hh,
                            center: V2::new(x, y),
                            radius: 0.,
                            angle: 0.,
                        },
                        &ShapeDef::default(),
                    );
                }
            }
        }
        Self {
            config,
            size,
            world,
            tick_every: FixedClock::ticks_every(
                config.hz,
                config.tick_hz.min(match trust {
                    Trust::App => 60.,
                    Trust::User => 30.,
                    Trust::Untrusted => 15.,
                }),
            ),
            clock,
            time,
            members: Map::default(),
            drawn: true,
            joints: 0,
            joint_limit,
            limit: limit as usize,
        }
    }

    fn remove(&mut self, id: InstanceId) {
        if let Some(m) = self.members.remove(&id) {
            self.world.destroy_body(m.id);
            if m.joined {
                self.joints = self.joints.saturating_sub(1);
            }
        }
    }

    fn add(
        &mut self,
        body: Body,
        spring: Option<Spring>,
        frame: Frame,
        position: V2,
        angle: f32,
    ) -> Option<(i32, bool)> {
        if self.members.len() >= self.config.limit.min(self.limit) {
            return None;
        }
        let s = self.config.scale;
        let hw = frame.width as f32 / s / 2.;
        let hh = frame.height as f32 / s / 2.;
        if !(hw > 0. && hh > 0.) {
            return None;
        }
        let geometry = if body.circle {
            Geometry::Circle {
                center: V2::ZERO,
                radius: body.radius.map_or(hw.min(hh), |r| r / s),
            }
        } else {
            let radius = (body.radius.unwrap_or(0.) / s)
                .min(hw.min(hh) - 0.001)
                .max(0.);
            Geometry::Box {
                half_width: hw - radius,
                half_height: hh - radius,
                center: V2::ZERO,
                angle: 0.,
                radius,
            }
        };
        let id = self.world.create_body(&BodyDef {
            angle,
            linear_velocity: body.velocity / s,
            angular_velocity: body.spin,
            linear_damping: body.linear,
            angular_damping: body.angular,
            gravity_scale: body.gravity,
            fixed_rotation: body.fixed,
            ..BodyDef::new(body.kind, position)
        });
        if !self.world.is_valid(id) {
            return None;
        }
        let mut shape = ShapeDef {
            density: body.density,
            friction: body.friction,
            restitution: body.restitution,
            sensor: body.sensor,
            events: false,
            ..ShapeDef::default()
        };
        if !body.collide {
            shape.category = 0x40000000;
            shape.mask = 0
        }
        if self.world.add_shape(id, &geometry, &shape) < 0 {
            self.world.destroy_body(id);
            return None;
        }
        let mut joined = false;
        if let Some(spring) = spring
            && self.joints < self.joint_limit
        {
            let ground = self.world.ground_body();
            let mut joint = JointDef::new(JointType::Distance, ground, id);
            joint.local_anchor_a = spring.anchor.map_or(position, |p| p / s);
            joint.length = spring.length / s;
            joint.enable_spring = true;
            joint.hertz = spring.hertz;
            joint.damping_ratio = spring.damping;
            joined = self.world.create_joint(&joint) >= 0;
            self.joints += usize::from(joined);
        }
        Some((id, joined))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const WORLD: InstanceId = InstanceId(1);
    const ITEM: InstanceId = InstanceId(2);
    const FRAME: Frame = Frame {
        x: 0.,
        y: 0.,
        width: 12.,
        height: 12.,
    };

    fn config() -> Config {
        Config {
            gravity: V2::ZERO,
            scale: 50.,
            bounds: false,
            paused: false,
            hz: 120,
            substeps: 4,
            tick_hz: 30.,
            time_scale: 1.,
            limit: 4000,
        }
    }

    fn moving() -> Body {
        Body {
            kind: BodyType::Dynamic,
            circle: false,
            radius: Some(2.),
            velocity: V2::new(28., 21.),
            spin: -48. * PI / 180.,
            angular: 5.,
            linear: 0.,
            fixed: false,
            gravity: 1.,
            density: 1.,
            friction: 0.6,
            restitution: 0.,
            sensor: false,
            collide: true,
        }
    }

    fn sample(worlds: &mut Simulations, config: Config, time: f64) -> Transform {
        worlds.begin(WORLD, FRAME, config, Trust::App, time);
        worlds
            .place(WORLD, ITEM, moving(), None, FRAME, V2::ZERO, 0.)
            .unwrap()
    }

    #[test]
    fn physics_ticks_report_the_clock_without_consuming_world_steps() {
        let mut worlds = Simulations::default();
        sample(&mut worlds, config(), 0.);
        worlds.finish();
        let first = worlds.worlds[&WORLD].ticks(1. / 60.);
        assert_eq!(
            first,
            PhysicsTicks {
                time: 0.0167,
                interval: 1. / 30.,
                count: 1
            }
        );
        assert_eq!(worlds.worlds[&WORLD].ticks(1. / 60.), first);
        sample(&mut worlds, config(), 1. / 60.);
        worlds.finish();
        assert_eq!(worlds.worlds[&WORLD].ticks(1. / 30.).count, 0);
        assert_eq!(worlds.worlds[&WORLD].ticks(1. / 20.).count, 1);
    }

    #[test]
    fn a_body_only_moves_on_new_ticks_and_the_container_releases_it() {
        let mut worlds = Simulations::default();
        let first = sample(&mut worlds, config(), 0.);
        assert!(worlds.finish());
        let next = sample(&mut worlds, config(), 1. / 60.);
        assert!(worlds.finish());
        assert!(next.p.x > first.p.x && next.q.y < 0.);
        assert_eq!(next, sample(&mut worlds, config(), 1. / 60.));
        assert!(worlds.finish());
        assert_eq!(first, sample(&mut worlds, config(), 0.));
        assert!(worlds.finish());
        assert!(!worlds.finish());
        assert!(worlds.worlds.is_empty());
        let paused = Config {
            paused: true,
            ..config()
        };
        assert_eq!(first, sample(&mut worlds, paused, 0.));
        assert!(!worlds.finish());
        assert_eq!(first, sample(&mut worlds, paused, 4.));
    }

    #[test]
    fn world_and_document_limits_bound_allocations() {
        for (trust, limit, joints) in [
            (Trust::App, 4000, 4000),
            (Trust::User, 1000, 1000),
            (Trust::Untrusted, 200, 100),
        ] {
            let sim = Simulation::new(config(), [10., 20.], trust, 0.);
            assert_eq!((sim.limit, sim.joint_limit), (limit, joints));
        }
        let mut worlds = Simulations::default();
        worlds.begin(
            WORLD,
            FRAME,
            Config {
                limit: 1,
                ..config()
            },
            Trust::App,
            0.,
        );
        let spring = Spring {
            anchor: None,
            length: 0.,
            damping: 0.83,
            hertz: 3.,
        };
        assert!(
            worlds
                .place(WORLD, ITEM, moving(), Some(spring), FRAME, V2::ZERO, 0.)
                .is_some()
        );
        assert_eq!(worlds.worlds[&WORLD].joints, 1);
        assert!(
            worlds
                .place(WORLD, InstanceId(3), moving(), None, FRAME, V2::ZERO, 0.)
                .is_none()
        );
        assert!(worlds.finish());
        worlds.begin(
            WORLD,
            FRAME,
            Config {
                limit: 1,
                ..config()
            },
            Trust::App,
            1. / 60.,
        );
        assert!(!worlds.finish());
        assert_eq!(worlds.worlds[&WORLD].joints, 0);
        for i in 1..=17 {
            worlds.begin(InstanceId(i), FRAME, config(), Trust::App, 0.);
        }
        assert_eq!(worlds.worlds.len(), 16);
    }
}
