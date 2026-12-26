use crate::{
    Point,
    number::{HALF_TURN, max, min},
};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CastHit {
    pub fraction: f32,
    pub normal: Point,
    pub body: i32,
    pub velocity: Point,
    pub one_way: bool,
}

impl CastHit {
    pub fn new(fraction: f32, normal: Point, body: i32) -> Self {
        Self { fraction, normal, body, velocity: [0.0; 2], one_way: false }
    }
}

pub trait PlatformerWorld {
    fn cast(&self, half_size: Point, from: Point, by: Point, one_way: bool) -> Option<CastHit>;
}

#[derive(Clone, Debug, PartialEq)]
pub struct PlatformerTuning {
    pub speed: f32,
    pub acceleration: f32,
    pub deceleration: f32,
    pub air_acceleration: f32,
    pub jump_speed: f32,
    pub low_jump_gravity: f32,
    pub fall_gravity: f32,
    pub max_fall_speed: f32,
    pub coyote_time: f32,
    pub jump_buffer: f32,
    pub slope_cos: f32,
    pub snap: f32,
    pub air_jumps: i64,
    pub skin: f32,
    pub drop_time: f32,
}

impl Default for PlatformerTuning {
    fn default() -> Self {
        Self {
            speed: 6.0,
            acceleration: 60.0,
            deceleration: 70.0,
            air_acceleration: 35.0,
            jump_speed: 13.0,
            low_jump_gravity: 2.6,
            fall_gravity: 1.7,
            max_fall_speed: 22.0,
            coyote_time: 0.1,
            jump_buffer: 0.12,
            slope_cos: (50.0 * HALF_TURN / 180.0).cos(),
            snap: 0.25,
            air_jumps: 0,
            skin: 0.01,
            drop_time: 0.25,
        }
    }
}

impl PlatformerTuning {
    pub fn slope_degrees(&self) -> f32 {
        max(-1.0, min(1.0, self.slope_cos)).acos() * 180.0 / HALF_TURN
    }

    pub fn set_slope_degrees(&mut self, degrees: f32) {
        self.slope_cos = (max(0.0, min(89.0, degrees)) * HALF_TURN / 180.0).cos();
    }

    fn walkable(&self, normal: Point) -> bool {
        -normal[1] >= self.slope_cos
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct PlatformerInput {
    pub walk: f32,
    pub jump: bool,
    pub down: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum PlatformerMode {
    Idle,
    Run,
    Jump,
    Fall,
}

impl PlatformerMode {
    pub fn name(self) -> &'static str {
        match self {
            Self::Idle => "idle",
            Self::Run => "run",
            Self::Jump => "jump",
            Self::Fall => "fall",
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct PlatformerState {
    pub position: Point,
    pub velocity: Point,
    pub grounded: bool,
    pub ground_normal: Point,
    pub ground_body: i32,
    pub ground_velocity: Point,
    pub ground_one_way: bool,
    pub coyote: f32,
    pub buffer: f32,
    pub jump_held: bool,
    pub rising: bool,
    pub air_jumps: i64,
    pub drop: f32,
    drop_origin: Point,
    pub facing: f32,
    pub wall: f32,
    pub landed: bool,
    pub landing_speed: f32,
    pub jumped: bool,
    pub mode: PlatformerMode,
}

fn plus(a: Point, b: Point) -> Point {
    [a[0] + b[0], a[1] + b[1]]
}

fn minus(a: Point, b: Point) -> Point {
    [a[0] - b[0], a[1] - b[1]]
}

fn times(a: Point, factor: f32) -> Point {
    [a[0] * factor, a[1] * factor]
}

fn dot(a: Point, b: Point) -> f32 {
    a[0] * b[0] + a[1] * b[1]
}

fn tangent([x, y]: Point) -> Point {
    [-y, x]
}

fn approach(value: f32, target: f32, delta: f32) -> f32 {
    if value < target { min(value + delta, target) } else { max(value - delta, target) }
}

fn advance(from: Point, by: Point, hit: &CastHit, skin: f32) -> Point {
    let length = dot(by, by).sqrt();
    if length > 1e-9 { plus(from, times(by, max(0.0, hit.fraction - skin / length))) } else { from }
}

struct Sweep<'a, W> {
    world: &'a W,
    half_size: Point,
    skin: f32,
}

impl<W: PlatformerWorld> Sweep<'_, W> {
    fn cast(&self, from: Point, by: Point, one_way: bool) -> Option<CastHit> {
        self.world.cast(self.half_size, from, by, one_way)
    }

    fn slide(&self, from: Point, by: Point, one_way: bool) -> (Point, Option<CastHit>) {
        match self.cast(from, by, one_way) {
            Some(hit) => (advance(from, by, &hit, self.skin), Some(hit)),
            None => (plus(from, by), None),
        }
    }
}

struct Motion {
    position: Point,
    velocity: Point,
    landing_speed: Option<f32>,
    reach: f32,
}

impl PlatformerState {
    pub fn new(position: Point) -> Self {
        Self {
            position,
            velocity: [0.0; 2],
            grounded: false,
            ground_normal: [0.0, -1.0],
            ground_body: -1,
            ground_velocity: [0.0; 2],
            ground_one_way: false,
            coyote: 0.0,
            buffer: 0.0,
            jump_held: false,
            rising: false,
            air_jumps: 0,
            drop: 0.0,
            drop_origin: [0.0; 2],
            facing: 1.0,
            wall: 0.0,
            landed: false,
            landing_speed: 0.0,
            jumped: false,
            mode: PlatformerMode::Fall,
        }
    }

    pub fn step<W: PlatformerWorld>(
        &mut self,
        input: PlatformerInput,
        tuning: &PlatformerTuning,
        gravity: f32,
        half_size: Point,
        dt: f32,
        world: &W,
    ) {
        if dt <= 0.0 || !dt.is_finite() {
            return;
        }
        let sweep = Sweep { world, half_size, skin: tuning.skin };
        let was_grounded = self.grounded;
        self.landed = false;
        self.jumped = false;
        self.wall = 0.0;
        let pressed = input.jump && !self.jump_held;
        self.count_down(input, pressed, tuning, dt);
        let mut velocity = [self.run(input.walk, tuning, dt), self.velocity[1]];
        if pressed || self.buffer > 0.0 {
            self.leave_ground(input, &mut velocity, tuning, dt);
        }
        velocity[1] = self.fall(velocity[1], input.jump, tuning, gravity, dt);

        let carry = if self.grounded { self.ground_velocity } else { [0.0; 2] };
        let mut motion = Motion { position: self.position, velocity, landing_speed: None, reach: tuning.skin };
        self.travel(&sweep, tuning, dt, carry[0], &mut motion);

        let rise = carry[1] * dt;
        if rise < 0.0 {
            motion.position = sweep.slide(motion.position, [0.0, rise], false).0;
        }
        if motion.velocity[1] >= 0.0 {
            self.settle(&sweep, tuning, max(0.0, rise), &mut motion);
            if self.grounded && !was_grounded {
                self.landed = true;
                self.landing_speed = motion.landing_speed.unwrap_or(motion.velocity[1]);
            }
            if self.grounded {
                motion.velocity[1] = 0.0;
            }
        } else {
            self.lift_off();
        }

        let Motion { position, velocity, .. } = motion;
        if self.drop > 0.0
            && let Some(platform) = sweep.cast(self.drop_origin, [0.0, 2.0 * tuning.skin], true)
            && platform.one_way
        {
            self.drop_origin = plus(self.drop_origin, times(platform.velocity, dt));
            let depth = -dot(minus(position, self.drop_origin), self.ground_normal);
            if depth > 3.0 * tuning.skin {
                self.drop = 0.0;
            }
        }

        self.position = position;
        self.velocity = velocity;
        self.mode = match self.grounded {
            true if velocity[0].abs() > tuning.speed * 0.08 => PlatformerMode::Run,
            true => PlatformerMode::Idle,
            false if velocity[1] < 0.0 => PlatformerMode::Jump,
            false => PlatformerMode::Fall,
        };
    }

    fn count_down(&mut self, input: PlatformerInput, pressed: bool, tuning: &PlatformerTuning, dt: f32) {
        self.buffer = if pressed { tuning.jump_buffer } else { max(0.0, self.buffer - dt) };
        self.jump_held = input.jump;
        if self.grounded {
            self.coyote = tuning.coyote_time;
            self.air_jumps = tuning.air_jumps;
        } else {
            self.coyote = max(0.0, self.coyote - dt);
        }
        self.drop = max(0.0, self.drop - dt);
    }

    fn run(&mut self, walk: f32, tuning: &PlatformerTuning, dt: f32) -> f32 {
        let walk = if walk.is_finite() { max(-1.0, min(1.0, walk)) } else { 0.0 };
        let target = walk * tuning.speed;
        let speed = self.velocity[0];
        let rate = if !self.grounded {
            tuning.air_acceleration
        } else if target.abs() < 1e-4 {
            tuning.deceleration
        } else if speed * target < 0.0 {
            tuning.acceleration + tuning.deceleration
        } else {
            tuning.acceleration
        };
        if walk.abs() > 0.01 {
            self.facing = if walk < 0.0 { -1.0 } else { 1.0 };
        }
        approach(speed, target, rate * dt)
    }

    fn leave_ground(&mut self, input: PlatformerInput, velocity: &mut Point, tuning: &PlatformerTuning, dt: f32) {
        if self.grounded && input.down && self.ground_one_way {
            self.drop = tuning.drop_time;
            self.drop_origin = plus(self.position, times(self.ground_velocity, dt));
        } else if self.grounded || self.coyote > 0.0 || self.air_jumps > 0 {
            if !self.grounded && self.coyote <= 0.0 {
                self.air_jumps -= 1;
            }
            velocity[1] = -tuning.jump_speed;
            self.rising = true;
            self.jumped = true;
        } else {
            return;
        }
        self.buffer = 0.0;
        self.coyote = 0.0;
        self.grounded = false;
    }

    fn fall(&mut self, speed: f32, held: bool, tuning: &PlatformerTuning, gravity: f32, dt: f32) -> f32 {
        if self.grounded {
            return 0.0;
        }
        let mut pull = gravity;
        if speed < 0.0 {
            if self.rising && !held {
                pull *= tuning.low_jump_gravity;
            }
        } else {
            pull *= tuning.fall_gravity;
            self.rising = false;
        }
        min(speed + pull * dt, tuning.max_fall_speed)
    }

    fn travel<W: PlatformerWorld>(
        &mut self,
        sweep: &Sweep<W>,
        tuning: &PlatformerTuning,
        dt: f32,
        carry: f32,
        motion: &mut Motion,
    ) {
        let mut way = if self.grounded {
            times(tangent(self.ground_normal), motion.velocity[0] * dt)
        } else {
            times(motion.velocity, dt)
        };
        way[0] += carry * dt;
        for _ in 0..3 {
            if dot(way, way).is_nan() || dot(way, way) <= 1e-14 {
                return;
            }
            let Some(hit) = sweep.cast(motion.position, way, way[1] > 0.0 && self.drop <= 0.0) else {
                motion.position = plus(motion.position, way);
                return;
            };
            let normal = hit.normal;
            let mut rest;
            if self.grounded {
                motion.position = advance(motion.position, way, &hit, tuning.skin);
                rest = times(way, 1.0 - hit.fraction);
            } else {
                let closing = -dot(way, normal);
                let fraction =
                    if closing > 0.0 { max(0.0, hit.fraction - tuning.skin / closing) } else { hit.fraction };
                motion.position = plus(motion.position, times(way, fraction));
                rest = times(way, 1.0 - fraction);
            }
            if tuning.walkable(normal) && (self.grounded || motion.velocity[1] >= 0.0) {
                rest = times(tangent(normal), rest[0]);
                if self.grounded {
                    self.ground_normal = normal;
                } else {
                    motion.landing_speed.get_or_insert(motion.velocity[1]);
                    motion.reach = tuning.skin / max(0.01, -normal[1]) + max(tuning.skin, 1e-6);
                    motion.velocity[1] = 0.0;
                }
            } else {
                self.bump(normal, &mut rest, &mut motion.velocity);
            }
            way = rest;
        }
    }

    fn bump(&mut self, normal: Point, rest: &mut Point, velocity: &mut Point) {
        let into = dot(*rest, normal);
        if into < 0.0 {
            *rest = minus(*rest, times(normal, into));
        }
        let steep = normal[0].abs() > 0.5;
        if steep {
            self.wall = if normal[0] > 0.0 { -1.0 } else { 1.0 };
        }
        if self.grounded {
            if steep && velocity[0] * normal[0] < 0.0 {
                velocity[0] = 0.0;
            }
            if rest[1] < 0.0 {
                rest[1] = 0.0;
            }
        } else {
            *velocity = minus(*velocity, times(normal, min(0.0, dot(*velocity, normal))));
            if normal[1] > 0.5 {
                self.rising = false;
            }
        }
    }

    fn settle<W: PlatformerWorld>(
        &mut self,
        sweep: &Sweep<W>,
        tuning: &PlatformerTuning,
        fall: f32,
        motion: &mut Motion,
    ) {
        let margin = max(tuning.skin * 0.1, 1e-6);
        let snap = if self.grounded { max(tuning.snap, tuning.skin) + margin } else { 0.0 };
        let probe = [0.0, fall + snap + motion.reach];
        let one_way = self.drop <= 0.0;
        if let Some(hit) = sweep.cast(motion.position, probe, one_way)
            && tuning.walkable(hit.normal)
        {
            motion.position = advance(motion.position, probe, &hit, tuning.skin);
            self.grounded = true;
            self.ground_normal = hit.normal;
            self.ground_body = hit.body;
            self.ground_velocity = hit.velocity;
            self.ground_one_way = hit.one_way;
            self.rising = false;
            return;
        }
        self.lift_off();
        if fall <= 0.0 || fall.is_nan() {
            return;
        }
        let down = [0.0, fall];
        let (position, steep) = sweep.slide(motion.position, down, one_way);
        motion.position = position;
        let Some(steep) = steep else { return };
        let mut rest = times(down, 1.0 - steep.fraction);
        rest = minus(rest, times(steep.normal, min(0.0, dot(rest, steep.normal))));
        if dot(rest, rest) > 1e-14 {
            motion.position = sweep.slide(motion.position, rest, false).0;
        }
        let into = dot(motion.velocity, steep.normal);
        if into < 0.0 {
            motion.velocity = minus(motion.velocity, times(steep.normal, into));
        }
    }

    fn lift_off(&mut self) {
        self.grounded = false;
        self.ground_body = -1;
        self.ground_velocity = [0.0; 2];
        self.ground_one_way = false;
    }
}
