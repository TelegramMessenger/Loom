mod links;
mod lookup;
mod polygon;
mod search;
mod table;
#[cfg(test)]
mod tests;

use crate::{
    Point3,
    number::{max, min},
};
use links::Links;
use lookup::Lookup;
use polygon::Polygons;
use search::Searcher;
use std::ops::Range;

pub const MAX_POLYGONS: usize = 4096;
pub const MAX_POLYGON_POINTS: usize = 16;

pub struct NavMesh {
    climb: f32,
    weld: f32,
    polygons: Polygons,
    lookup: Lookup,
    links: Links,
    searcher: Searcher,
}

fn setting(value: f32, limit: f32, usual: f32) -> f32 {
    if value.is_finite() { max(0.0, min(value, limit)) } else { usual }
}

impl NavMesh {
    pub fn new<P: AsRef<[Point3]>>(polygons: &[P], climb: f32, weld: f32) -> Self {
        let (climb, weld) = (setting(climb, 1e6, 0.35), setting(weld, 1e3, 0.01));
        let polygons = Polygons::new(polygons);
        let lookup = Lookup::new(&polygons, weld);
        let links = Links::new(&polygons, &lookup, climb, weld);
        let searcher = Searcher::new(polygons.len());
        Self { climb, weld, polygons, lookup, links, searcher }
    }

    pub fn climb(&self) -> f32 {
        self.climb
    }

    pub fn weld(&self) -> f32 {
        self.weld
    }

    pub fn polygon_count(&self) -> usize {
        self.polygons.len()
    }

    pub fn portal_count(&self) -> usize {
        self.links.ends.len() / 2
    }

    pub fn centroid(&self, polygon: usize) -> Point3 {
        self.polygons.shapes.get(polygon).map_or([0.0; 3], |shape| shape.centroid)
    }

    pub fn neighbours(&self, polygon: usize) -> Range<usize> {
        if polygon < self.polygon_count() { self.links.of(polygon) } else { 0..0 }
    }

    pub fn portal(&self, link: usize) -> Option<[Point3; 2]> {
        self.links.ends.get(link).map(|ends| [ends.left, ends.right])
    }

    pub fn height(&self, polygon: usize, x: f32, z: f32) -> f32 {
        self.polygons.shapes.get(polygon).map_or(0.0, |shape| shape.height(x, z))
    }

    pub fn polygon_at(&self, point: Point3, max_distance: f32) -> Option<usize> {
        self.lookup.polygon_at(&self.polygons, point, max_distance)
    }

    pub fn nearest(&mut self, point: Point3, max_distance: f32) -> Option<(usize, Point3)> {
        self.lookup.nearest(&self.polygons, point, max_distance)
    }

    pub fn find_path(&mut self, from: Point3, to: Point3, path: &mut Vec<Point3>) -> bool {
        path.clear();
        let Some(start) = self.nearest(from, f32::INFINITY) else {
            return false;
        };
        let Some(goal) = self.nearest(to, f32::INFINITY) else {
            return false;
        };
        if start.0 == goal.0 {
            path.extend([start.1, goal.1]);
            return true;
        }
        self.searcher.find(&self.links, start, goal, path)
    }
}
