use crate::shared_state::SharedState;
use crate::types::BodySim;
use crate::world::World;

impl World {
    pub fn states(&self) -> &[SharedState] {
        &self.states
    }

    pub fn sims(&self) -> &[BodySim] {
        &self.sims
    }

    pub fn geometry_rows(&self) -> usize {
        self.geometry_rows
    }

    pub fn awake_bodies(&self) -> &[i32] {
        self.awake.as_slice()
    }

    pub fn fast_bodies(&self) -> &[i32] {
        &self.fast
    }

    pub fn solved_contacts(&self) -> &[i32] {
        self.solved_contacts.as_slice()
    }

    pub fn island_parent(&self, body: i32) -> i32 {
        self.islands.parent(body)
    }

    pub fn set_island_parent(&mut self, body: i32, parent: i32) {
        self.islands.set_parent(body, parent);
    }
}
