use crate::world::World;

fn held<T>(list: &Vec<T>) -> usize {
    list.capacity() * size_of::<T>()
}

impl World {
    pub fn memory_report(&self) -> [(&'static str, usize); 31] {
        let solving = &self.solving.work;
        [
            ("states", held(&self.states)),
            ("sims", held(&self.sims)),
            ("free_bodies", held(&self.free_bodies)),
            ("shapes", held(&self.shapes)),
            ("polygons", self.polygons.bytes()),
            ("free_shapes", held(&self.free_shapes)),
            ("contacts", self.contacts.bytes()),
            ("pairs", self.pairs.bytes()),
            ("static_tree", self.static_tree.bytes()),
            ("dynamic_tree", self.dynamic_tree.bytes()),
            ("moves", held(&self.moves)),
            ("contacting", self.contacting.work.bytes() + self.contacting.bytes()),
            ("found_pairs", held(&self.found_pairs)),
            ("query_results", self.query_results.bytes()),
            ("awake", self.awake.bytes()),
            ("fast", held(&self.fast)),
            ("body_steps", solving.group_bytes()),
            ("coloring", solving.coloring.bytes()),
            ("contact_rows", solving.row_bytes() + self.solving.bytes()),
            ("solved_contacts", self.solved_contacts.bytes()),
            ("results", held(&self.results)),
            ("sweeps", held(&self.contacting.work.sweeps)),
            ("static_contacts", held(&self.static_contacts) + held(&self.last_static_contact)),
            ("joints", held(&self.joints) + held(&self.free_joints)),
            ("active_joints", self.active_joints.bytes() + self.joint_plan.bytes()),
            ("islands", self.islands.bytes()),
            ("changes", self.changes.bytes()),
            ("begin_events", held(&self.begin_events)),
            ("end_events", held(&self.end_events)),
            ("sensor_begin_events", held(&self.sensor_begin_events)),
            ("sensor_end_events", held(&self.sensor_end_events)),
        ]
    }

    pub fn memory_bytes(&self) -> usize {
        self.memory_report().into_iter().map(|(_, bytes)| bytes).sum()
    }
}
