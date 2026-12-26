pub struct BodyFlags;

impl BodyFlags {
    pub const ALIVE: u32 = 1;
    pub const AWAKE: u32 = 2;
    pub const BULLET: u32 = 4;
    pub const FIXED_ROTATION: u32 = 8;
    pub const SLEEP_ENABLED: u32 = 32;
    pub const DYNAMIC: u32 = 64;
    pub const KINEMATIC: u32 = 128;
}

pub const CONTACT_TOUCHING: u8 = 1;

pub trait IslandState {
    fn flags(&self) -> u32;
    fn set_flags(&mut self, flags: u32);
    fn is_moving(&self) -> bool;
    fn stop(&mut self);
}

pub trait IslandSim {
    fn sleep_time(&self) -> f32;
    fn set_sleep_time(&mut self, time: f32);
}

pub trait IslandContact {
    fn body_a(&self) -> i32;
    fn body_b(&self) -> i32;
    fn flags(&self) -> u8;
}

pub trait IslandJoint {
    fn alive(&self) -> bool;
}

#[derive(Clone, Debug, Default)]
pub struct BodyIslands {
    parents: Vec<i32>,
    least: Vec<f32>,
}

impl BodyIslands {
    pub const fn new() -> Self {
        Self {
            parents: Vec::new(),
            least: Vec::new(),
        }
    }

    #[inline(always)]
    pub fn bytes(&self) -> usize {
        (self.parents.capacity() + self.least.capacity()) * 4
    }

    #[inline(always)]
    pub fn parent(&self, body: i32) -> i32 {
        self.parents[body as usize]
    }

    #[inline(always)]
    pub fn set_parent(&mut self, body: i32, parent: i32) {
        self.parents[body as usize] = parent;
    }

    pub fn resize(&mut self, bodies: usize) {
        if self.parents.len() >= bodies {
            return;
        }
        self.parents.resize(bodies, -1);
        self.least.resize(bodies, f32::INFINITY);
    }

    #[inline(always)]
    pub fn root(&mut self, body: i32) -> i32 {
        let mut root = self.parents[body as usize];
        if root == body {
            return body;
        }
        while self.parents[root as usize] != root {
            root = self.parents[root as usize];
        }
        let mut i = body;
        while self.parents[i as usize] != root {
            let next = self.parents[i as usize];
            self.parents[i as usize] = root;
            i = next;
        }
        root
    }

    #[inline(always)]
    pub fn join(&mut self, a: i32, b: i32) {
        let first = self.root(a);
        let second = self.root(b);
        if first != second {
            self.parents[first.max(second) as usize] = first.min(second);
        }
    }

    #[inline(always)]
    fn connect_pair<S: IslandState, M: IslandSim>(
        &mut self,
        pa: i32,
        pb: i32,
        states: &[S],
        sims: &mut [M],
        waking_allowed: bool,
    ) -> bool {
        let a = pa as usize;
        let b = pb as usize;
        let fa = states[a].flags();
        let fb = states[b].flags();
        if (fa & fb & BodyFlags::DYNAMIC) != 0 {
            if !waking_allowed && (fa & fb & BodyFlags::AWAKE) == 0 {
                return false;
            }
            self.join(pa, pb);
        } else if (fa & BodyFlags::KINEMATIC) != 0 && (fb & BodyFlags::DYNAMIC) != 0 {
            if states[a].is_moving() {
                sims[b].set_sleep_time(0.0);
            }
        } else if (fb & BodyFlags::KINEMATIC) != 0
            && (fa & BodyFlags::DYNAMIC) != 0
            && states[b].is_moving()
        {
            sims[a].set_sleep_time(0.0);
        }
        true
    }

    #[allow(clippy::too_many_arguments)]
    pub fn join_islands<S, M, FC, FJ>(
        &mut self,
        bodies: &[i32],
        states: &[S],
        sims: &mut [M],
        contacts: &[i32],
        joints: &[i32],
        waking_allowed: bool,
        mut contact: FC,
        mut joint: FJ,
    ) -> bool
    where
        S: IslandState,
        M: IslandSim,
        FC: FnMut(i32) -> (i32, i32),
        FJ: FnMut(i32, &[S], &mut [M]) -> (i32, i32),
    {
        self.resize(states.len());
        for &b in bodies {
            let i = b as usize;
            self.parents[i] = if (states[i].flags() & BodyFlags::DYNAMIC) != 0 {
                b
            } else {
                -1
            };
            self.least[i] = f32::INFINITY;
        }
        for &c in contacts {
            let (pa, pb) = contact(c);
            if !self.connect_pair(pa, pb, states, sims, waking_allowed) {
                return false;
            }
        }
        for &j in joints {
            let (pa, pb) = joint(j, states, sims);
            if !self.connect_pair(pa, pb, states, sims, waking_allowed) {
                return false;
            }
        }
        for &i in bodies {
            if self.parents[i as usize] < 0 || (states[i as usize].flags() & BodyFlags::AWAKE) == 0 {
                continue;
            }
            let r = self.root(i) as usize;
            self.least[r] = self.least[r].min(sims[i as usize].sleep_time());
        }
        true
    }

    #[allow(clippy::neg_cmp_op_on_partial_ord)]
    pub fn sleep<S, M, FP>(
        &mut self,
        bodies: &[i32],
        states: &mut [S],
        sims: &mut [M],
        time_to_sleep: f32,
        mut platform: FP,
    ) -> usize
    where
        S: IslandState,
        M: IslandSim,
        FP: FnMut(i32, &mut [S], &mut [M]),
    {
        let mut awake_count = 0usize;
        for &b in bodies {
            let i = b as usize;
            let flags = states[i].flags();
            if (flags & BodyFlags::KINEMATIC) != 0 {
                if (flags & BodyFlags::AWAKE) != 0 {
                    if sims[i].sleep_time() >= time_to_sleep {
                        platform(b, states, sims);
                    } else {
                        awake_count += 1;
                    }
                }
                continue;
            }
            if self.parents[i] < 0 {
                continue;
            }
            let r = self.root(b) as usize;
            let time = self.least[r];
            if !(time < f32::INFINITY) {
                continue;
            }
            if time >= time_to_sleep {
                states[i].stop();
            } else {
                if (flags & BodyFlags::AWAKE) == 0 {
                    states[i].set_flags(flags | BodyFlags::AWAKE);
                    sims[i].set_sleep_time(0.0);
                }
                awake_count += 1;
            }
        }
        awake_count
    }

    #[allow(clippy::too_many_arguments)]
    pub fn sleep_world<S, M, C, J, FP, FJ>(
        &mut self,
        awake: &mut Vec<i32>,
        states: &mut [S],
        sims: &mut [M],
        contacts: &[C],
        solved_contacts: &mut Vec<i32>,
        contact_mask: u8,
        joints: &[J],
        active_joints: &mut Vec<i32>,
        time_to_sleep: f32,
        platform: FP,
        mut joint: FJ,
    ) -> usize
    where
        S: IslandState,
        M: IslandSim,
        C: IslandContact,
        J: IslandJoint,
        FP: FnMut(i32, &mut [S], &mut [M]),
        FJ: FnMut(i32, &[S], &mut [M]) -> (i32, i32),
    {
        let ok = self.join_islands(
            awake,
            states,
            sims,
            solved_contacts,
            active_joints,
            false,
            |id| {
                let c = &contacts[id as usize];
                (c.body_a(), c.body_b())
            },
            &mut joint,
        );
        if !ok {
            awake.clear();
            for (i, state) in states.iter().enumerate().take(sims.len()) {
                if (state.flags() & BodyFlags::ALIVE) != 0 {
                    awake.push(i as i32);
                }
            }
            solved_contacts.clear();
            for (i, c) in contacts.iter().enumerate() {
                if (c.flags() & contact_mask) == CONTACT_TOUCHING {
                    solved_contacts.push(i as i32);
                }
            }
            active_joints.clear();
            for (i, j) in joints.iter().enumerate() {
                if j.alive() {
                    active_joints.push(i as i32);
                }
            }
            self.join_islands(
                awake,
                states,
                sims,
                solved_contacts,
                active_joints,
                true,
                |id| {
                    let c = &contacts[id as usize];
                    (c.body_a(), c.body_b())
                },
                &mut joint,
            );
        }
        self.sleep(awake, states, sims, time_to_sleep, platform)
    }
}
