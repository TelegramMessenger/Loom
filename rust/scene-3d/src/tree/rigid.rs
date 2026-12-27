pub(crate) mod constraints;
pub(crate) mod vehicle;
use super::*;
use loom_game::FixedClock;
use loom_physics::{
    deformables::ParticleCollider,
    limits::Limits as BodyLimits,
    math::{M3, Quat, Transform, V3},
    shapes::Geometry,
    world::World,
    world_types::{BodyDef, BodyType, ShapeDef, WorldDef},
};
use std::collections::HashMap;
use vehicle::{Suspension, Vehicle, WheelSpec};

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Form {
    Box,
    Sphere,
    Capsule,
    Cylinder,
}

#[derive(Clone, Copy, PartialEq)]
pub(crate) struct Spec {
    pub suspension: Option<Suspension>,
    pub body: BodyDef,
    pub shape: ShapeDef,
    pub form: Form,
    pub pose: Pose,
    pub size: V,
}

struct Live {
    id: Id,
    key: u64,
    handle: i32,
    spec: Spec,
    driven: bool,
    base: Transform,
}

#[derive(Default)]
pub(crate) struct Bodies {
    pub specs: HashMap<u64, Spec>,
    pub constraints: constraints::Constraints,
    pub wheels: HashMap<u64, WheelSpec>,
    vehicles: std::collections::BTreeMap<i32, Vehicle>,
    old_wheels: Vec<Id>,
    pub gravity: V,
    world: Option<Box<World>>,
    live: Vec<Live>,
    handles: HashMap<u64, i32>,
    clock: Option<FixedClock>,
}

pub(crate) fn rotation(world: Matrix) -> Quat {
    let [x, y, z, w] = loom_terrain_particles::rig_math::rotation(world);
    Quat::new(x, y, z, w)
}

fn matrix(pose: Transform, size: V) -> Matrix {
    let mut m = IDENTITY;
    for ((col, axis), s) in m.iter_mut().zip(M3::from_quat(pose.q).cols).zip(size) {
        col[..3].copy_from_slice(&scale(axis.to_array(), s));
    }
    m[3][..3].copy_from_slice(&pose.p.to_array());
    m
}

impl Form {
    fn geometry(self, h: V, limits: BodyLimits) -> Geometry {
        let [x, y, z] = h.map(|a| a.min(limits.max_extent));
        match self {
            Form::Box => Geometry::Box {
                half_extents: V3::new(x, y, z),
            },
            Form::Sphere => Geometry::Sphere {
                radius: ((x + y + z) / 3.).max(0.005),
            },
            Form::Capsule => Geometry::Capsule {
                radius: x.max(z),
                half_height: (y - x.max(z)).max(0.),
            },
            Form::Cylinder => {
                let count = (limits.max_hull_points / 2).clamp(6, 16);
                let mut points = Vec::with_capacity(count * 2);
                for i in 0..count {
                    let angle = i as f32 / count as f32 * 2. * PI;
                    for b in [-y, y] {
                        points.push(V3::new(angle.cos() * x, b, angle.sin() * z));
                    }
                }
                Geometry::Hull { points }
            }
        }
    }
}

impl Trust {
    pub(crate) fn body_limits(self) -> BodyLimits {
        match self {
            Trust::App => BodyLimits::APP,
            Trust::User => BodyLimits::USER,
            Trust::Untrusted => BodyLimits::UNTRUSTED,
        }
    }
}

#[derive(Debug, PartialEq)]
pub struct BodyState {
    pub position: V,
    pub center: V,
    pub rotation: V4,
    pub velocity: V,
    pub spin: V,
    pub forward: V,
    pub up: V,
    pub right: V,
    pub mass: f32,
    pub awake: bool,
}

impl Snapshot<'_> {
    pub(crate) fn body(&self, id: Id) -> Option<BodyState> {
        let bodies = &self.data.bodies;
        let world = bodies.world.as_ref()?;
        let &handle = bodies.handles.get(&self.key(id)?)?;
        if !world.is_valid(handle) {
            return None;
        }
        let q = world.rotation(handle);
        let axis = |v| loom_physics::math::rotate(q, V3::from_array(v)).to_array();
        Some(BodyState {
            position: world.position(handle).to_array(),
            center: world.center(handle).to_array(),
            rotation: [q.x, q.y, q.z, q.w],
            velocity: world.linear_velocity(handle).to_array(),
            spin: world.angular_velocity(handle).to_array(),
            forward: axis([0., 0., -1.]),
            up: axis([0., 1., 0.]),
            right: axis([1., 0., 0.]),
            mass: world.mass(handle),
            awake: world.is_awake(handle),
        })
    }
}

impl Scene {
    pub(crate) fn reset_bodies(&mut self) {
        let d = &mut self.data;
        for item in std::mem::take(&mut d.bodies.live) {
            if d.driven.remove(&item.id).is_some()
                && let Some(i) = d.resolve(item.id)
            {
                d.queue(i);
            }
        }
        for v in std::mem::take(&mut d.bodies.vehicles).into_values() {
            for id in v.ids() {
                if d.driven.remove(&id).is_some()
                    && let Some(i) = d.resolve(id)
                {
                    d.queue(i);
                }
            }
        }
        d.physics_awake = false;
        d.bodies.constraints.reset();
        d.bodies.handles.clear();
        d.bodies.world = None;
        d.bodies.clock = None;
    }
}

impl Bodies {
    pub(crate) fn wake(&mut self) {
        if let Some(world) = self.world.as_mut() {
            for item in &self.live {
                world.wake(item.handle);
            }
        }
    }

    pub(crate) fn command(&mut self, key: u64, name: &str, v: V) -> bool {
        let Some(world) = self.world.as_mut() else {
            return false;
        };
        let Some(&handle) = self.handles.get(&key) else {
            return false;
        };
        if name == "g3d.drive" {
            let Some(vehicle) = self.vehicles.get_mut(&handle) else {
                return false;
            };
            vehicle.drive(v);
            world.wake(handle);
            return true;
        }
        let v = V3::from_array(v);
        match name {
            "g3d.push" => world.set_linear_velocity(handle, world.linear_velocity(handle) + v),
            "g3d.impulse" => world.apply_linear_impulse(handle, v, None),
            "g3d.setVelocity" => world.set_linear_velocity(handle, v),
            "g3d.spin" => {
                world.set_angular_velocity(handle, world.angular_velocity(handle) + v * (PI / 180.))
            }
            "g3d.place" => {
                world.set_transform(handle, v, world.rotation(handle));
                world.set_linear_velocity(handle, V3::ZERO);
                world.set_angular_velocity(handle, V3::ZERO);
            }
            _ => return false,
        }
        world.wake(handle);
        true
    }

    pub(super) fn present(&self) -> bool {
        !self.specs.is_empty() || !self.live.is_empty()
    }
    pub(super) fn colliders(&self) -> Vec<ParticleCollider> {
        let Some(world) = self.world.as_ref() else {
            return Vec::new();
        };
        world
            .particle_colliders(64, false)
            .into_iter()
            .filter(|s| !s.sensor)
            .map(|s| ParticleCollider {
                center: s.pose.p,
                half: s.half,
                rotation: s.pose.q,
                rounded: s.radius,
                category: s.category,
                mask: s.mask,
                one_way: false,
                is_3d: true,
            })
            .collect()
    }

    fn insert(world: &mut World, spec: Spec, node: Node, placed: Placed) -> Option<i32> {
        let bounds = node.shape?;
        let axes: [f32; 3] =
            std::array::from_fn(|i| length(xyz(placed.world[i])) * node.size[i].abs());
        if !axes.iter().all(|s| s.is_finite() && *s > 1e-6) {
            return None;
        }
        let mut def = spec.body;
        def.position = V3::from_array(xyz(placed.world[3]));
        def.rotation = rotation(placed.world);
        let mut shape = spec.shape;
        let mut center = mul(scale(add(bounds.lo, bounds.hi), 0.5), axes);
        let mut half = mul(scale(sub(bounds.hi, bounds.lo), 0.5), axes);
        for i in 0..3 {
            if half[i] < 0.05 {
                center[i] -= 0.05 - half[i];
                half[i] = 0.05;
            }
        }
        shape.position = V3::from_array(center);
        let geometry = spec.form.geometry(half, world.def.limits);
        let handle = world.create_body(def);
        if handle < 0 {
            return None;
        }
        if world.add_shape(handle, &geometry, shape) < 0 {
            world.destroy_body(handle);
            return None;
        }
        Some(handle)
    }

    pub(super) fn advance(&mut self, t: &mut Tables, trust: Trust, dt: f32, time: f32) {
        if self.specs.is_empty() && self.live.is_empty() {
            return;
        }
        let gravity = V3::from_array(self.gravity);
        let world = self.world.get_or_insert_with(|| {
            let mut def = WorldDef::new(gravity);
            def.limits = trust.body_limits();
            def.workers = 1;
            Box::new(World::new(def))
        });
        if world.def.gravity != gravity {
            world.def.gravity = gravity;
            for item in &self.live {
                world.wake(item.handle);
            }
        }
        self.old_wheels
            .extend(self.vehicles.values().flat_map(Vehicle::ids));
        self.live.retain(|item| {
            if self.specs.get(&item.key) == Some(&item.spec)
                && t.resolve(item.id).is_some_and(|i| t.placed[i].shown)
            {
                return true;
            }
            self.vehicles.remove(&item.handle);
            self.handles.remove(&item.key);
            world.destroy_body(item.handle);
            if t.driven.remove(&item.id).is_some()
                && let Some(i) = t.resolve(item.id)
            {
                t.queue(i);
            }
            false
        });
        self.constraints.prune(world, &self.handles);
        if self.live.len() < self.specs.len() {
            for i in 0..t.keys.len() {
                let Some(key) = t.keys[i] else { continue };
                let Some(&spec) = self.specs.get(&key) else {
                    continue;
                };
                if !t.links[i].alive || !t.placed[i].shown || self.handles.contains_key(&key) {
                    continue;
                }
                let mut placed = t.placed[i];
                if t.links[i].queued {
                    let local = t.nodes[i].pose.matrix();
                    let parent = t.links[i].parent;
                    placed.world = if parent == NONE {
                        local
                    } else {
                        multiply(t.placed[parent].world, local)
                    };
                }
                let Some(handle) = Self::insert(world, spec, t.nodes[i], placed) else {
                    continue;
                };
                let driven = match spec.body.body_type {
                    BodyType::Dynamic => true,
                    BodyType::Kinematic => {
                        spec.body.linear_velocity != V3::ZERO
                            || spec.body.angular_velocity != V3::ZERO
                    }
                    BodyType::Static => false,
                };
                self.handles.insert(key, handle);
                if let Some(spec) = spec.suspension
                    && self.vehicles.len() < 8
                {
                    self.vehicles
                        .insert(handle, Vehicle::new(key, handle, spec));
                }
                self.live.push(Live {
                    base: world.transform(handle),
                    id: t.id(i),
                    key,
                    handle,
                    spec,
                    driven,
                });
            }
        }
        self.constraints.connect(world, &self.handles, &self.live);
        if !self.vehicles.is_empty() {
            for item in &self.live {
                if let Some(v) = self.vehicles.get_mut(&item.handle) {
                    v.attach(t, &self.wheels, world.def.limits, item.base);
                }
            }
        }
        for id in self.old_wheels.drain(..) {
            if !self.vehicles.values().any(|v| v.ids().any(|i| i == id))
                && t.driven.remove(&id).is_some()
                && let Some(i) = t.resolve(id)
            {
                t.queue(i)
            }
        }
        let clock = self.clock.get_or_insert_with(|| FixedClock::new(60, 4));
        let due = clock.advance(f64::from(dt));
        for _ in 0..due {
            for vehicle in self.vehicles.values_mut() {
                vehicle.step(world, clock.dt() as f32)
            }
            world.step(clock.dt() as f32, 4);
        }
        t.physics_awake = false;
        for item in &self.live {
            if !item.driven {
                continue;
            }
            let awake = world.is_awake(item.handle);
            let xf =
                world.interpolated_transform(item.handle, if awake { clock.alpha() } else { 1. });
            if dt > 0.
                && let Some(v) = self.vehicles.get(&item.handle)
            {
                v.draw(t, xf);
            }
            let transform = matrix(xf, item.spec.pose.scale);
            t.physics_awake |= awake;
            if t.driven.insert(item.id, transform) != Some(transform) {
                t.queue(item.id.index as usize);
            }
        }
        if !t.roots.is_empty() {
            let before = t.changed.len();
            t.update(time);
            for &i in &t.changed[..before] {
                t.links[i].marked = true;
            }
            let mut n = before;
            for i in before..t.changed.len() {
                let index = t.changed[i];
                if !t.links[index].marked {
                    t.changed[n] = index;
                    n += 1;
                }
            }
            t.changed.truncate(n);
            for &i in &t.changed[..before] {
                t.links[i].marked = false;
            }
        }
    }
}
