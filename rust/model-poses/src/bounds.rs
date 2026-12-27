pub use loom_scene_3d::Bounds;
use loom_terrain_particles::rig_math::Vec3;

const APPLE: bool = cfg!(target_vendor = "apple");

pub(crate) trait Ext: Sized {
    const EMPTY: Self;
    const ZERO: Self;
    fn add(&mut self, other: Self);
    fn around(center: Vec3, reach: Vec3) -> Self;
    fn wider(self, reach: f32) -> Self;
}

impl Ext for Bounds {
    const EMPTY: Self = Self {
        lo: [f32::MAX; 3],
        hi: [-f32::MAX; 3],
    };
    const ZERO: Self = Self {
        lo: [0.0; 3],
        hi: [0.0; 3],
    };

    fn add(&mut self, other: Self) {
        *self = self.union(other);
    }

    fn around(center: Vec3, reach: Vec3) -> Self {
        Self {
            lo: std::array::from_fn(|i| center[i] - reach[i]),
            hi: std::array::from_fn(|i| center[i] + reach[i]),
        }
    }

    fn wider(self, reach: f32) -> Self {
        Self {
            lo: self.lo.map(|v| v - reach),
            hi: self.hi.map(|v| v + reach),
        }
    }
}

pub(crate) fn magnitude(v: f32) -> f32 {
    if APPLE {
        v.abs()
    } else if v < 0.0 {
        -v
    } else {
        v
    }
}

pub(crate) fn low(a: Vec3, b: Vec3) -> Vec3 {
    std::array::from_fn(|i| {
        if APPLE {
            a[i].min(b[i])
        } else {
            lower(a[i], b[i])
        }
    })
}

pub(crate) fn high(a: Vec3, b: Vec3) -> Vec3 {
    std::array::from_fn(|i| {
        if APPLE {
            a[i].max(b[i])
        } else {
            higher(a[i], b[i])
        }
    })
}

pub(crate) fn lower(a: f32, b: f32) -> f32 {
    if b < a { b } else { a }
}

pub(crate) fn higher(a: f32, b: f32) -> f32 {
    if b >= a { b } else { a }
}
