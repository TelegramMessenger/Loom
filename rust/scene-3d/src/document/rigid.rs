use super::*;
use crate::tree::rigid::constraints::Constraint;
use crate::tree::rigid::vehicle::{Suspension, VEHICLE_BIT, WheelSpec};
use crate::tree::rigid::{Form, Spec};
use loom_physics::math::{Quat, V3};
use loom_physics::world_types::{BodyDef, BodyType, ShapeDef};
use loom_physics::world_types::{JointDef, JointType};

impl Record<'_> {
    pub(super) fn collision_bits(self) -> (u32, u32) {
        let bits = |name, fallback| {
            self.get(name)
                .and_then(|v| self.values.double(v))
                .filter(|n| n.is_finite())
                .map_or(fallback, |n| n as u32)
        };
        if !self.boolean("collide", true) {
            (0, 0)
        } else {
            (bits("category", 1), bits("mask", u32::MAX))
        }
    }
    pub(super) fn wheel(self) -> Option<WheelSpec> {
        let r = Record::new(self.values, self.get("body")?);
        if r.text("type") != Some("wheel") {
            return None;
        }
        Some(WheelSpec {
            name: r.text("vehicle")?.to_owned(),
            chassis: None,
            drive: r.boolean("drive", true),
            steer: r.get("steer").map(|_| r.boolean("steer", false)),
        })
    }

    pub(super) fn rigid(self, node: Node, trust: Trust) -> Option<Spec> {
        if self.text("kind") != Some("mesh") {
            return None;
        }
        let r = Record::new(self.values, self.get("body")?);
        let kind = r.text("type")?;
        let body_type = match kind {
            "static" | "sensor" => BodyType::Static,
            "kinematic" => BodyType::Kinematic,
            "dynamic" | "custom" | "breakable" | "vehicle" => BodyType::Dynamic,
            _ => return None,
        };
        let form = match r.text("shape").or_else(|| self.text("shape")) {
            Some("sphere") => Form::Sphere,
            Some("capsule") => Form::Capsule,
            Some("cylinder") => Form::Cylinder,
            _ => Form::Box,
        };
        let mut body = BodyDef::new(body_type, V3::ZERO, Quat::IDENTITY);
        body.linear_velocity =
            V3::from_array(r.vector("velocity", [0.; 3]).map(|v| v.clamp(-400., 400.)));
        body.angular_velocity = V3::from_array(
            r.vector("spin", [0.; 3])
                .map(|v| v.clamp(-36000., 36000.) * (PI / 180.)),
        );
        body.linear_damping = r.float("linearDamping", 0.).clamp(0., 100.);
        body.angular_damping = r.float("angularDamping", 0.05).clamp(0., 100.);
        body.gravity_scale = r.float("gravityScale", 1.).clamp(-100., 100.);
        body.bullet = r.boolean("bullet", false);
        body.fixed_rotation = r.boolean("fixedRotation", false);
        let (density, friction, restitution) = match r.text("material") {
            Some("rubber") => (1.1, 0.85, 0.78),
            Some("ice") => (0.92, 0.025, 0.08),
            Some("wood") => (0.65, 0.55, 0.22),
            Some("metal") => (7.8, 0.35, 0.15),
            Some("jelly") => (1., 0.75, 0.05),
            _ => (1., 0.6, 0.),
        };
        let mut shape = ShapeDef::new(
            r.float("density", density).clamp(0.001, 1000.),
            r.float("friction", friction).clamp(0., 10.),
            r.float("restitution", restitution)
                .clamp(0., trust.body_limits().max_restitution),
            kind == "sensor" || r.boolean("sensor", false),
            r.boolean("events", false),
        );
        (shape.category, shape.mask) = r.collision_bits();
        let suspension = (kind == "vehicle").then(|| {
            if shape.category != 0 {
                shape.category = VEHICLE_BIT
                    | if r.get("category").is_some() {
                        shape.category
                    } else {
                        0
                    };
            }
            Suspension {
                engine: r.float("engine", 12.).clamp(0., 1000.),
                brake: r.float("brake", 20.).clamp(0., 1000.),
                steer: r.float("steer", 30.).clamp(0., 80.) * loom_physics::math::SWIFT_FLOAT_PI
                    / 180.,
                hertz: r.float("hertz", 4.).clamp(0.5, 30.),
                damping: r.float("damping", 0.5).clamp(0., 5.),
                travel: r
                    .float("travel", 0.3)
                    .clamp(0.01, trust.body_limits().max_extent),
                grip: r.float("grip", 1.2).clamp(0., 10.),
            }
        });
        Some(Spec {
            suspension,
            body,
            shape,
            form,
            pose: node.pose,
            size: node.size,
        })
    }
}

impl Record<'_> {
    pub(super) fn constraints(self, trust: Trust) -> Vec<Constraint> {
        self.list("joints")
            .unwrap_or_default()
            .iter()
            .take(16)
            .filter_map(|&v| {
                if !matches!(v, Value::Record(_)) {
                    return None;
                }
                let r = Record::new(self.values, v);
                let kind = r.text("kind").unwrap_or("ball");
                let ty = match kind {
                    "gear" | "pulley" => return None,
                    "hinge" | "revolute" | "motor" => JointType::Hinge,
                    "wheel" => JointType::Wheel,
                    "fixed" | "weld" => JointType::Fixed,
                    "slider" | "prismatic" => JointType::Slider,
                    "distance" | "spring" | "rope" | "mouse" => JointType::Distance,
                    _ => JointType::Ball,
                };
                let ext = trust.body_limits().max_extent;
                let mut d = JointDef::new(ty, -1, -1);
                let vector = |name, limit: f32| {
                    let a = r.list(name)?;
                    let n = |i: usize| {
                        self.values
                            .double(*a.get(i)?)
                            .filter(|v| v.is_finite())
                            .map(|v| (v as f32).clamp(-limit, limit))
                    };
                    Some(V3::new(n(0)?, n(1)?, n(2)?))
                };
                d.local_anchor_a = vector("at", ext).unwrap_or_default();
                d.world_anchor_b = vector("anchor", ext);
                let axis = vector("axis", 1e6).unwrap_or(if ty == JointType::Slider {
                    V3::new(1., 0., 0.)
                } else {
                    V3::new(0., 1., 0.)
                });
                if axis.len_sq() > 1e-12 {
                    d.world_axis = Some(axis.normalize())
                }
                d.collide_connected = r.boolean("collide", false);
                let angular = ty == JointType::Hinge;
                let radians = loom_physics::math::SWIFT_FLOAT_PI / 180.;
                let unit = if angular { radians } else { 1. };
                let reversed =
                    matches!(ty, JointType::Hinge | JointType::Slider | JointType::Wheel);
                if r.get("lower").is_some() || r.get("upper").is_some() {
                    d.enable_limit = true;
                    let limit = if angular { 180. } else { ext };
                    let lower = r.float("lower", -limit).clamp(-ext, ext) * unit;
                    let upper = r.float("upper", limit).clamp(-ext, ext) * unit;
                    (d.lower, d.upper) = if reversed {
                        (-upper, -lower)
                    } else {
                        (lower, upper)
                    };
                }
                let number = |name| {
                    r.get(name)
                        .and_then(|v| self.values.double(v))
                        .filter(|v| v.is_finite())
                        .map(|v| v as f32)
                };
                if let Some(motor) = number("motor") {
                    d.enable_motor = true;
                    let speed = motor
                        * if ty == JointType::Wheel {
                            radians
                        } else {
                            unit
                        };
                    d.motor_speed = speed.clamp(-1000., 1000.) * if reversed { -1. } else { 1. };
                    d.max_motor_force = r.float("force", 1000.).clamp(0., 1e7);
                }
                if ty == JointType::Distance {
                    if kind == "mouse" {
                        d.length = 0.
                    }
                    if let Some(l) = number("length") {
                        d.length = l.clamp(0., ext)
                    }
                    if r.get("min").is_some() || r.get("max").is_some() || kind == "rope" {
                        d.enable_limit = true;
                        d.lower = r.float("min", 0.).clamp(0., ext);
                        d.upper = r.float("max", ext).clamp(0., ext);
                    }
                }
                if matches!(kind, "spring" | "mouse" | "wheel") || r.get("hertz").is_some() {
                    d.enable_spring = true;
                    d.hertz = r.float("hertz", 4.).clamp(0., 240.);
                    d.damping_ratio = r.float("damping", 0.5).clamp(0., 100.);
                }
                Some(Constraint {
                    target: r.text("to").unwrap_or_default().to_owned(),
                    key: None,
                    def: d,
                    measure_rope: kind == "rope" && number("max").is_none(),
                })
            })
            .collect()
    }
}
