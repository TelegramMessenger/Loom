#![forbid(unsafe_code)]

use std::array;
use std::collections::{HashMap, HashSet};

pub const BAND_HEIGHT: usize = 16;
pub const LANE_WORK: f64 = 25_000_000.0;
pub const WORK: f64 = LANE_WORK * 4.0;
pub const STILL_WORK: f64 = WORK * 60.0;
pub const PER_RUN: f64 = 30.0;
pub const MARGIN: f64 = 0.75;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Detail {
    pub step: usize,
    pub is_plain: bool,
}

impl Default for Detail {
    fn default() -> Self {
        Self {
            step: 1,
            is_plain: false,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct MaterialWork {
    pub node: usize,
    pub cost: f64,
    pub blocks: [f64; 8],
    pub detail: Detail,
}

impl MaterialWork {
    pub fn work_at(&self, step: usize) -> f64 {
        if !step.is_power_of_two() {
            return f64::INFINITY;
        }
        self.blocks
            .get(step.trailing_zeros() as usize)
            .map_or(f64::INFINITY, |blocks| self.cost * blocks)
    }

    pub fn work(&self, detail: Detail) -> f64 {
        if detail.is_plain {
            0.0
        } else {
            self.work_at(detail.step)
        }
    }
}

pub struct MaterialBudget {
    steps: HashMap<usize, usize>,
    plain: HashSet<usize>,
    share: f64,
}

impl Default for MaterialBudget {
    fn default() -> Self {
        Self {
            steps: HashMap::new(),
            plain: HashSet::new(),
            share: WORK,
        }
    }
}

impl MaterialBudget {
    pub fn settle(&mut self, materials: &mut [MaterialWork]) {
        let mut order: Vec<_> = materials
            .iter()
            .enumerate()
            .map(|(index, material)| (index, material.work_at(BAND_HEIGHT)))
            .collect();
        order.sort_by(|a, b| work_order(b.1, a.1));
        for &(index, least) in &order {
            let material = &mut materials[index];
            material.detail.is_plain =
                (least > WORK || least.is_nan()) || self.plain.contains(&material.node);
        }
        let mut sum: f64 = order
            .iter()
            .filter(|(i, _)| !materials[*i].detail.is_plain)
            .map(|(_, least)| least)
            .sum();
        for &(index, least) in &order {
            if sum > WORK && !materials[index].detail.is_plain {
                materials[index].detail.is_plain = true;
                sum -= least;
            }
        }
        for &(index, least) in order.iter().rev() {
            if materials[index].detail.is_plain && sum + least <= WORK * MARGIN {
                materials[index].detail.is_plain = false;
                sum += least;
            }
        }

        let before = self.share;
        self.share = WORK;
        while self.share > 1.0
            && (self.share > before && self.fit(materials, false) > WORK * MARGIN
                || self.fit(materials, true) > WORK)
        {
            self.share /= 2.0;
        }

        self.plain.clear();
        self.steps.clear();
        for material in materials {
            if material.detail.is_plain {
                self.plain.insert(material.node);
            }
            if material.detail.step > 1 {
                self.steps
                    .entry(material.node)
                    .and_modify(|step| *step = (*step).max(material.detail.step))
                    .or_insert(material.detail.step);
            }
        }
    }

    fn fit(&self, materials: &mut [MaterialWork], remembering: bool) -> f64 {
        let mut sum = 0.0;
        for material in materials
            .iter_mut()
            .filter(|material| !material.detail.is_plain)
        {
            let known = if remembering {
                self.steps.get(&material.node).copied().unwrap_or(1)
            } else {
                1
            };
            let mut step = 1;
            while step < BAND_HEIGHT
                && material.work_at(step) > self.share * if step < known { MARGIN } else { 1.0 }
            {
                step *= 2;
            }
            material.detail.step = step;
            sum += material.work_at(step);
        }
        sum
    }
}

fn work_order(a: f64, b: f64) -> std::cmp::Ordering {
    match (a.is_nan(), b.is_nan()) {
        (true, false) => std::cmp::Ordering::Greater,
        (false, true) => std::cmp::Ordering::Less,
        _ => a.partial_cmp(&b).unwrap_or(std::cmp::Ordering::Equal),
    }
}

pub fn sharpened(materials: &[MaterialWork]) -> Option<Vec<Detail>> {
    let mut details: Vec<_> = materials.iter().map(|material| material.detail).collect();
    let mut left = STILL_WORK - materials.iter().map(|m| m.work(m.detail)).sum::<f64>();
    let mut order: Vec<_> = (0..materials.len()).collect();
    order.sort_by(|&a, &b| work_order(materials[a].work_at(1), materials[b].work_at(1)));
    let mut changed = false;
    for index in order {
        let material = &materials[index];
        let held = material.work(details[index]);
        let limit = if details[index].is_plain {
            BAND_HEIGHT + 1
        } else {
            details[index].step
        };
        let mut step = 1;
        while step <= BAND_HEIGHT {
            if material.work_at(step) - held <= left {
                break;
            }
            step *= 2;
        }
        if step <= BAND_HEIGHT && step < limit {
            left -= material.work_at(step) - held;
            details[index] = Detail {
                step,
                is_plain: false,
            };
            changed = true;
        }
    }
    changed.then_some(details)
}

#[derive(Clone, Copy, Debug)]
pub enum Argument<'a> {
    Number(f64),
    Bool(bool),
    List(&'a [Argument<'a>]),
    Text { value: &'a str, number: Option<f64> },
    Other,
}

fn argument_number(value: Argument<'_>) -> f32 {
    let value = match value {
        Argument::Number(value) => value,
        Argument::Bool(value) => u8::from(value).into(),
        Argument::Text { number, .. } => number.unwrap_or(0.0),
        _ => 0.0,
    };
    if value.is_nan() {
        1e6
    } else {
        value.clamp(-1e6, 1e6) as f32
    }
}

fn argument_color(text: &str) -> [f32; 4] {
    let text = text.strip_prefix('#').unwrap_or(text);
    let rgb = match text {
        "white" => 0xffffff,
        "black" => 0,
        "red" => 0xe5484d,
        "green" => 0x30a46c,
        "blue" => 0x0091ff,
        "yellow" => 0xf5d90a,
        "orange" => 0xf76808,
        "gray" | "grey" => 0x8b8d98,
        _ => {
            let Ok(bits) = u32::from_str_radix(text, 16) else {
                return [0.0; 4];
            };
            match text.len() {
                3 if text.bytes().all(|digit| digit.is_ascii_hexdigit()) => {
                    (((bits >> 8) * 17) << 16)
                        | ((((bits >> 4) & 15) * 17) << 8)
                        | ((bits & 15) * 17)
                }
                6 => bits,
                8 => return bits.to_be_bytes().map(|channel| f32::from(channel) / 255.0),
                _ => return [0.0; 4],
            }
        }
    };
    ((rgb << 8) | 255)
        .to_be_bytes()
        .map(|channel| f32::from(channel) / 255.0)
}

pub fn arguments(values: &[Argument<'_>]) -> [[f32; 4]; 8] {
    array::from_fn(
        |index| match values.get(index).copied().unwrap_or(Argument::Other) {
            value @ (Argument::Number(_) | Argument::Bool(_)) => {
                [argument_number(value), 0.0, 0.0, 0.0]
            }
            Argument::List(items) => {
                array::from_fn(|i| items.get(i).copied().map_or(0.0, argument_number))
            }
            Argument::Text { value, .. } => argument_color(value),
            Argument::Other => [0.0; 4],
        },
    )
}

fn cross([ax, ay, az]: [f32; 3], [bx, by, bz]: [f32; 3]) -> [f32; 3] {
    [ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx]
}

pub fn inverse([a, b, c]: [[f32; 3]; 3]) -> [[f32; 3]; 3] {
    let rows = [cross(b, c), cross(c, a), cross(a, b)];
    let d = a[0] * rows[0][0] + a[1] * rows[0][1] + a[2] * rows[0][2];
    let k = if d.abs() > 1e-12 { 1.0 / d } else { 0.0 };
    array::from_fn(|column| array::from_fn(|row| rows[row][column] * k))
}

#[derive(Clone, Copy, Debug, Default)]
pub struct SurfaceReads {
    pub world: bool,
    pub view: bool,
    pub screen: bool,
    pub local: bool,
    pub local_view: bool,
}

impl SurfaceReads {
    pub fn is_flat(self) -> bool {
        !(self.world || self.view || self.screen || self.local || self.local_view)
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct MaterialBinding {
    pub eye: [f32; 3],
    pub local_eye: [f32; 3],
    pub model: [[f32; 3]; 3],
    pub light: [f32; 4],
    pub viewport: [f32; 2],
    pub time: f32,
    pub scale: f32,
    pub arguments: [[f32; 4]; 8],
}

#[derive(Clone, Copy, Debug)]
pub struct Uniforms {
    pub camera: [f32; 4],
    pub light: [f32; 4],
    pub viewport: [f32; 4],
    pub time: [f32; 4],
    pub scale: [f32; 4],
    pub model: [f32; 9],
    pub arguments: [[f32; 4]; 8],
}

impl MaterialBinding {
    pub fn uniforms(&self) -> Uniforms {
        Uniforms {
            camera: extend(self.eye, 1.0),
            light: self.light,
            viewport: [self.viewport[0], self.viewport[1], 0.0, 0.0],
            time: [self.time, 0.0, 0.0, 0.0],
            scale: [self.scale, 0.0, 0.0, 0.0],
            model: array::from_fn(|i| self.model[i / 3][i % 3]),
            arguments: self.arguments,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub base: [f32; 4],
    pub screen: [f32; 2],
    pub local: [f32; 3],
    pub local_normal: [f32; 3],
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ShaderInputs {
    pub world: [f32; 4],
    pub normal: [f32; 4],
    pub color: [f32; 4],
    pub view: [f32; 4],
    pub screen: [f32; 4],
    pub local: [f32; 4],
    pub local_normal: [f32; 4],
    pub local_view: [f32; 4],
}

fn extend([x, y, z]: [f32; 3], w: f32) -> [f32; 4] {
    [x, y, z, w]
}

fn unit([x, y, z]: [f32; 3]) -> [f32; 4] {
    let squared = x * x + y * y + z * z;
    if squared > 0.0 {
        let length = squared.sqrt();
        [x / length, y / length, z / length, 0.0]
    } else {
        [x, y, z, 0.0]
    }
}

impl Point {
    pub fn shader_inputs(&self, binding: &MaterialBinding) -> ShaderInputs {
        ShaderInputs {
            world: extend(self.world, 0.0),
            normal: unit(self.normal),
            color: self.base,
            view: unit(array::from_fn(|i| binding.eye[i] - self.world[i])),
            screen: [self.screen[0], self.screen[1], 0.0, 0.0],
            local: extend(self.local, 0.0),
            local_normal: unit(self.local_normal),
            local_view: unit(array::from_fn(|i| binding.local_eye[i] - self.local[i])),
        }
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Vertex {
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub color: [f32; 4],
    pub glyph: usize,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct LocalVertex {
    pub point: [f32; 3],
    pub normal: [f32; 3],
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Triangle {
    pub corners: [usize; 3],
    pub surface: usize,
    pub min: [i32; 2],
    pub weight: [f32; 3],
    pub weight_x: [f32; 3],
    pub weight_y: [f32; 3],
}

impl Triangle {
    pub fn shares(&self, [x, y]: [usize; 2]) -> [f32; 3] {
        let dx = (x as i64 - i64::from(self.min[0])) as f32;
        let dy = (y as i64 - i64::from(self.min[1])) as f32;
        let weights: [f32; 3] =
            array::from_fn(|i| self.weight[i] + self.weight_x[i] * dx + self.weight_y[i] * dy);
        let sum = weights[0] + weights[1] + weights[2];
        if sum > 0.0 {
            weights.map(|weight| weight / sum)
        } else {
            [1.0 / 3.0; 3]
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Material {
    pub slot: usize,
    pub step: usize,
    pub shared: u32,
    pub binding: MaterialBinding,
}

pub struct Frame<'a> {
    pub size: [usize; 2],
    pub triangles: &'a [Triangle],
    pub vertices: &'a [Vertex],
    pub locals: &'a [LocalVertex],
    pub surface_shaders: &'a [Option<usize>],
    pub materials: &'a [Material],
}

#[derive(Clone, Copy)]
struct Corners {
    vertices: [Vertex; 3],
    locals: [LocalVertex; 3],
}

impl Corners {
    fn point(&self, shares: [f32; 3], screen: [f32; 2]) -> Point {
        let [a, b, c] = self.vertices;
        let [p, q, r] = self.locals;
        Point {
            world: mixed(a.world, b.world, c.world, shares),
            normal: mixed(a.normal, b.normal, c.normal, shares),
            base: mixed(a.color, b.color, c.color, shares),
            screen,
            local: mixed(p.point, q.point, r.point, shares),
            local_normal: mixed(p.normal, q.normal, r.normal, shares),
        }
    }
}

fn mixed<const N: usize>(a: [f32; N], b: [f32; N], c: [f32; N], shares: [f32; 3]) -> [f32; N] {
    array::from_fn(|i| a[i] + (b[i] - a[i]) * shares[1] + (c[i] - a[i]) * shares[2])
}

impl Frame<'_> {
    fn corners(&self, triangle: &Triangle) -> Option<Corners> {
        let [a, b, c] = triangle.corners;
        let vertices = [
            *self.vertices.get(a)?,
            *self.vertices.get(b)?,
            *self.vertices.get(c)?,
        ];
        let [p, q, r] = vertices.map(|vertex| vertex.glyph);
        let locals = [
            *self.locals.get(p)?,
            *self.locals.get(q)?,
            *self.locals.get(r)?,
        ];
        Some(Corners { vertices, locals })
    }

    pub fn point(&self, triangle: u32, position: [usize; 2]) -> Option<Point> {
        let triangle = self.triangles.get(triangle as usize)?;
        let screen = array::from_fn(|axis| (position[axis] as f32 + 0.5) / self.size[axis] as f32);
        Some(
            self.corners(triangle)?
                .point(triangle.shares(position), screen),
        )
    }

    pub fn owner(&self, triangle: u32, material: usize) -> Option<u32> {
        let detail = self.materials.get(material)?;
        if !detail.step.is_power_of_two() {
            return None;
        }
        if detail.step.trailing_zeros() >= detail.shared {
            return Some(u32::MAX - u32::try_from(material).ok()?);
        }
        let current = self.triangles.get(triangle as usize)?;
        let Some(prior) = triangle.checked_sub(1) else {
            return Some(triangle);
        };
        let previous = self.triangles.get(prior as usize)?;
        if current.surface != previous.surface
            || current
                .corners
                .iter()
                .filter(|corner| previous.corners.contains(corner))
                .count()
                != 2
        {
            return Some(triangle);
        }
        let normal = self.vertices.get(current.corners[0])?.normal;
        let agrees = current.corners[1..]
            .iter()
            .chain(&previous.corners)
            .all(|&corner| {
                self.vertices
                    .get(corner)
                    .is_some_and(|vertex| vertex.normal == normal)
            });
        Some(if agrees { prior } else { triangle })
    }
}

#[derive(Clone, Copy)]
pub struct Quad {
    pub triangle: u32,
    pub material: usize,
    pub shares: [[f32; 3]; 4],
    pub position: [usize; 2],
    pub seen: [bool; 4],
    pub clashes: bool,
}

pub trait Shader {
    fn bind(&mut self, slot: usize, material: usize, uniforms: Uniforms) -> bool;
    fn scalar(&mut self, slot: usize, inputs: ShaderInputs) -> [f32; 4];
    fn quad(&mut self, slot: usize, inputs: [ShaderInputs; 4], mask: [bool; 4]) -> [[f32; 3]; 4];
}

#[derive(Clone, Copy)]
struct Block {
    stamp: usize,
    owner: u32,
    color: [f32; 3],
}

#[derive(Default)]
pub struct Blocks {
    table: Vec<Block>,
    rest: HashMap<(u32, usize, usize), [f32; 3]>,
    columns: usize,
    stamp: usize,
    band: Option<usize>,
    clashed: bool,
}

impl Blocks {
    pub fn bytes(&self) -> usize {
        self.table.capacity() * size_of::<Block>()
            + self.rest.capacity() * size_of::<((u32, usize, usize), [f32; 3])>()
    }

    pub fn begin(&mut self, width: usize, coarse: bool) -> bool {
        self.band = None;
        self.columns = width / 2 + 1;
        let count = if coarse {
            let Some(count) = self.columns.checked_mul(BAND_HEIGHT / 2) else {
                return false;
            };
            count
        } else {
            0
        };
        if count != self.table.len() {
            self.table = Vec::new();
            if self.table.try_reserve_exact(count).is_err() {
                return false;
            }
            self.table.resize(
                count,
                Block {
                    stamp: 0,
                    owner: 0,
                    color: [0.0; 3],
                },
            );
        }
        true
    }

    pub fn enter(&mut self, band: usize) {
        if self.band != Some(band) {
            self.band = Some(band);
            self.stamp = self.stamp.wrapping_add(1);
            if self.stamp == 0 {
                self.table.iter_mut().for_each(|block| block.stamp = 0);
                self.stamp = 1;
            }
            self.clashed = false;
            self.rest.clear();
        }
    }

    fn index(&self, column: usize, line: usize) -> Option<usize> {
        if column >= self.columns {
            return None;
        }
        line.checked_mul(self.columns)?.checked_add(column)
    }

    pub fn color(&self, owner: u32, column: usize, line: usize) -> Option<[f32; 3]> {
        let block = self.table.get(self.index(column, line)?)?;
        if block.stamp == self.stamp && block.owner == owner {
            Some(block.color)
        } else {
            self.pixel(owner, column, line)
        }
    }

    pub fn keep(&mut self, owner: u32, column: usize, line: usize, color: [f32; 3]) {
        let Some(index) = self.index(column, line) else {
            return;
        };
        let Some(block) = self.table.get_mut(index) else {
            return;
        };
        if block.stamp == self.stamp {
            self.rest.insert((block.owner, column, line), block.color);
        }
        *block = Block {
            stamp: self.stamp,
            owner,
            color,
        };
    }

    pub fn pixel(&self, owner: u32, column: usize, line: usize) -> Option<[f32; 3]> {
        self.rest.get(&(owner, column, line)).copied()
    }

    pub fn keep_pixel(&mut self, owner: u32, column: usize, line: usize, color: [f32; 3]) {
        self.rest.insert((owner, column, line), color);
    }
}

pub struct Lane {
    blocks: Blocks,
    bound: Vec<Option<usize>>,
    last_owner: Option<(u32, u32)>,
    runs: usize,
}

pub struct Band<'a> {
    pub ids: &'a [[u32; 4]],
    pub top: usize,
}

impl Lane {
    pub fn new(slots: usize) -> Self {
        Self {
            blocks: Blocks::default(),
            bound: vec![None; slots],
            last_owner: None,
            runs: 0,
        }
    }

    pub fn begin(&mut self, width: usize, coarse: bool) -> bool {
        self.bound.fill(None);
        self.last_owner = None;
        self.runs = 0;
        self.blocks.begin(width, coarse)
    }

    pub fn runs(&self) -> usize {
        self.runs
    }

    pub fn bytes(&self) -> usize {
        self.blocks.bytes()
    }

    fn bind(&mut self, shader: &mut impl Shader, index: usize, material: &Material) -> bool {
        let Some(bound) = self.bound.get_mut(material.slot) else {
            return false;
        };
        if *bound != Some(index) {
            if !shader.bind(material.slot, index, material.binding.uniforms()) {
                return false;
            }
            *bound = Some(index);
        }
        true
    }

    pub fn colors(
        &mut self,
        frame: &Frame<'_>,
        band: &Band<'_>,
        quad: Quad,
        shader: &mut impl Shader,
    ) -> [[f32; 3]; 4] {
        let Some(material) = frame.materials.get(quad.material) else {
            return [[0.0; 3]; 4];
        };
        let [x, y] = quad.position;
        if !material.step.is_power_of_two()
            || material.step > BAND_HEIGHT
            || x >= frame.size[0]
            || y >= frame.size[1]
        {
            return [[0.0; 3]; 4];
        }
        self.blocks.enter(y / BAND_HEIGHT);
        if material.step > 1 {
            return self.coarse(frame, band, quad, material, shader);
        }
        self.blocks.clashed |= quad.clashes;
        if !self.blocks.clashed {
            return self.shaded(frame, quad, material, shader);
        }
        let line = y % BAND_HEIGHT;
        let mut colors = [[0.0; 3]; 4];
        let mut pending = quad.seen;
        for (i, color) in colors.iter_mut().enumerate().filter(|(i, _)| quad.seen[*i]) {
            if let Some(held) = self.blocks.pixel(quad.triangle, x + i, line) {
                *color = held;
                pending[i] = false;
            }
        }
        if pending.contains(&true) {
            let made = self.shaded(
                frame,
                Quad {
                    seen: pending,
                    ..quad
                },
                material,
                shader,
            );
            for i in (0..4).filter(|&i| pending[i]) {
                colors[i] = made[i];
                if quad.clashes {
                    self.blocks.keep_pixel(quad.triangle, x + i, line, made[i]);
                }
            }
        }
        colors
    }

    fn shaded(
        &mut self,
        frame: &Frame<'_>,
        quad: Quad,
        material: &Material,
        shader: &mut impl Shader,
    ) -> [[f32; 3]; 4] {
        let Some(corners) = frame
            .triangles
            .get(quad.triangle as usize)
            .and_then(|t| frame.corners(t))
        else {
            return [[0.0; 3]; 4];
        };
        let [x, y] = quad.position;
        let [width, height] = material.binding.viewport;
        let points = array::from_fn(|i| {
            corners.point(
                quad.shares[i],
                [
                    (i as f32 + x as f32 + 0.5) / width,
                    (y as f32 + 0.5) / height,
                ],
            )
        });
        self.shade_quad(points, quad.seen, material, quad.material, shader)
    }

    fn shade_quad(
        &mut self,
        points: [Point; 4],
        mask: [bool; 4],
        material: &Material,
        index: usize,
        shader: &mut impl Shader,
    ) -> [[f32; 3]; 4] {
        if !self.bind(shader, index, material) {
            return [[0.0; 3]; 4];
        }
        self.runs += mask.iter().filter(|&&visible| visible).count();
        shader.quad(
            material.slot,
            points.map(|point| point.shader_inputs(&material.binding)),
            mask,
        )
    }

    fn shade_coarse(
        &mut self,
        points: [Point; 4],
        count: usize,
        material: &Material,
        index: usize,
        shader: &mut impl Shader,
    ) -> [[f32; 3]; 4] {
        if count != 1 {
            return self.shade_quad(
                points,
                array::from_fn(|i| i < count),
                material,
                index,
                shader,
            );
        }
        if !self.bind(shader, index, material) {
            return [[0.0; 3]; 4];
        }
        self.runs += 1;
        let [r, g, b, _] = shader.scalar(material.slot, points[0].shader_inputs(&material.binding));
        [[r, g, b]; 4]
    }

    fn coarse(
        &mut self,
        frame: &Frame<'_>,
        band: &Band<'_>,
        quad: Quad,
        material: &Material,
        shader: &mut impl Shader,
    ) -> [[f32; 3]; 4] {
        let (triangle, index, step) = (quad.triangle, quad.material, material.step);
        let owner = match self.last_owner {
            Some((last, owner)) if last == triangle => owner,
            _ => {
                let Some(owner) = frame.owner(triangle, index) else {
                    return [[0.0; 3]; 4];
                };
                self.last_owner = Some((triangle, owner));
                owner
            }
        };
        let [x, y] = quad.position;
        let Some(line) = y.checked_sub(band.top).map(|y| y / step) else {
            return [[0.0; 3]; 4];
        };
        let mut colors = [[0.0; 3]; 4];
        for (i, color) in colors.iter_mut().enumerate().filter(|(i, _)| quad.seen[*i]) {
            let column = (x + i) / step;
            if let Some(held) = self.blocks.color(owner, column, line) {
                *color = held;
                continue;
            }
            let middle = |column| band.middle(frame, owner, index, column, line, step);
            let Some(first) = middle(column).or_else(|| frame.point(triangle, [x + i, y])) else {
                continue;
            };
            let mut points = [Point::default(); 4];
            let mut columns = [column; 4];
            let mut count = 1;
            points[0] = first;
            for next in column + 1..column + 4 {
                if next.saturating_mul(step) >= frame.size[0]
                    || self.blocks.color(owner, next, line).is_some()
                {
                    continue;
                }
                if let Some(point) = middle(next) {
                    points[count] = point;
                    columns[count] = next;
                    count += 1;
                }
            }
            let made = self.shade_coarse(points, count, material, index, shader);
            for k in 0..count {
                self.blocks.keep(owner, columns[k], line, made[k]);
            }
            *color = made[0];
        }
        colors
    }
}

impl Band<'_> {
    pub fn middle(
        &self,
        frame: &Frame<'_>,
        owner: u32,
        index: usize,
        column: usize,
        line: usize,
        step: usize,
    ) -> Option<Point> {
        let [width, height] = frame.size;
        let half = step / 2;
        let x = column
            .checked_mul(step)?
            .checked_add(half)?
            .min(width.checked_sub(1)?);
        let y = line
            .checked_mul(step)?
            .checked_add(half)?
            .min(height.checked_sub(self.top)?.checked_sub(1)?);
        let found = self.ids.get(y.checked_mul(width)?.checked_add(x)?)?;
        for (i, &id) in found.iter().enumerate() {
            if id == 0 || (i > 0 && id == found[i - 1]) {
                continue;
            }
            let triangle = id - 1;
            let surface = frame.triangles.get(triangle as usize)?.surface;
            if frame.surface_shaders.get(surface) == Some(&Some(index))
                && frame.owner(triangle, index) == Some(owner)
            {
                return frame.point(triangle, [x, y + self.top]);
            }
        }
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn work_items(costs: &[(f64, f64)]) -> Vec<MaterialWork> {
        costs
            .iter()
            .enumerate()
            .map(|(node, &(pixels, triangles))| MaterialWork {
                node,
                cost: 1.0,
                blocks: array::from_fn(|power| {
                    if pixels.is_nan() {
                        pixels
                    } else {
                        pixels.min(pixels / f64::from(1 << (2 * power)) + triangles)
                    }
                }),
                detail: Detail::default(),
            })
            .collect()
    }

    fn settle(budget: &mut MaterialBudget, costs: &[(f64, f64)]) -> Vec<Detail> {
        let mut items = work_items(costs);
        budget.settle(&mut items);
        items.iter().map(|item| item.detail).collect()
    }

    #[test]
    fn budgets_select_blocks_and_keep_hysteresis() {
        for (costs, steps) in [
            (vec![(WORK / 2.0, 0.0); 2], vec![1, 1]),
            (
                vec![(WORK * 3.0, 0.0), (WORK / 100.0, 0.0), (0.0, 0.0)],
                vec![2, 1, 1],
            ),
            (vec![(WORK / 40.0, 0.0); 60], vec![2; 60]),
            (vec![(WORK * 240.0, 0.0), (WORK / 100.0, 0.0)], vec![16, 1]),
            (vec![(WORK * 9.0, WORK * 0.9), (0.0, 0.0)], vec![16, 1]),
        ] {
            let details = settle(&mut MaterialBudget::default(), &costs);
            assert_eq!(
                details
                    .into_iter()
                    .map(|detail| detail.step)
                    .collect::<Vec<_>>(),
                steps
            );
        }
        let mut budget = MaterialBudget::default();
        for (factor, step) in [(1.1, 2), (0.9, 2), (0.7, 1)] {
            assert_eq!(settle(&mut budget, &[(WORK * factor, 0.0)])[0].step, step);
        }
        let details = settle(
            &mut MaterialBudget::default(),
            &[(f64::INFINITY, 0.0), (f64::NAN, 0.0), (WORK / 100.0, 0.0)],
        );
        assert_eq!(
            details
                .iter()
                .map(|detail| detail.is_plain)
                .collect::<Vec<_>>(),
            [true, true, false]
        );
        let details = settle(
            &mut MaterialBudget::default(),
            &[
                (WORK * 9.0, WORK * 0.6),
                (WORK * 9.0, WORK * 0.7),
                (WORK / 100.0, WORK / 200.0),
            ],
        );
        assert_eq!(
            details
                .iter()
                .map(|detail| detail.is_plain)
                .collect::<Vec<_>>(),
            [false, true, false]
        );
    }

    #[test]
    fn budget_bounds_total_work_on_varying_scenes() {
        let mut state = 11_u64;
        let mut random = || {
            state = state
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            f64::from((state >> 40) as u32) / f64::from(1 << 24)
        };
        for scene in 0..3000 {
            let costs: Vec<_> = (0..1 + scene % 60)
                .map(|_| {
                    (
                        WORK * (random() * 16.0 - 12.0).exp2(),
                        WORK * (random() * 14.0 - 14.0).exp2(),
                    )
                })
                .collect();
            let mut items = work_items(&costs);
            MaterialBudget::default().settle(&mut items);
            assert!(
                items.iter().map(|item| item.work(item.detail)).sum::<f64>() <= WORK * 1.000001,
                "{scene}"
            );
        }
    }

    #[test]
    fn sharpening_prefers_cheaper_materials_and_preserves_the_rest() {
        let detail = |step| Detail {
            step,
            is_plain: false,
        };
        let plain = Detail {
            step: 1,
            is_plain: true,
        };
        let compare = |costs: &[f64], prior: &[Detail]| {
            let mut items = work_items(&costs.iter().map(|&cost| (cost, 0.0)).collect::<Vec<_>>());
            for (item, &detail) in items.iter_mut().zip(prior) {
                item.detail = detail;
            }
            sharpened(&items)
        };
        assert_eq!(compare(&[WORK / 2.0; 2], &[detail(1); 2]), None);
        assert_eq!(
            compare(&[WORK * 3.0, WORK], &[detail(4), detail(2)]),
            Some(vec![detail(1); 2])
        );
        assert_eq!(
            compare(&[STILL_WORK * 0.99, STILL_WORK * 1.5], &[detail(16); 2]),
            Some(vec![detail(1), detail(16)])
        );
        assert_eq!(
            compare(&[STILL_WORK * 3.0], &[detail(16)]),
            Some(vec![detail(2)])
        );
        assert_eq!(
            compare(&[WORK * 9.0, f64::INFINITY, f64::NAN], &[plain; 3]),
            Some(vec![detail(1), plain, plain])
        );
        assert_eq!(compare(&[STILL_WORK * 300.0], &[detail(16)]), None);
    }

    #[test]
    fn arguments_and_inverse_match_material_inputs() {
        let vector = [
            Argument::Text {
                value: "2.5",
                number: Some(2.5),
            },
            Argument::Bool(true),
            Argument::Number(-2e6),
            Argument::Other,
            Argument::Number(42.0),
        ];
        let encoded = arguments(&[
            Argument::Number(f64::NAN),
            Argument::List(&vector),
            Argument::Text {
                value: "#fa8",
                number: None,
            },
            Argument::Text {
                value: "#02030405",
                number: None,
            },
            Argument::Text {
                value: "red",
                number: None,
            },
            Argument::Text {
                value: "Red",
                number: None,
            },
        ]);
        assert_eq!(encoded[0], [1e6, 0.0, 0.0, 0.0]);
        assert_eq!(encoded[1], [2.5, 1.0, -1e6, 0.0]);
        assert_eq!(encoded[2], [1.0, 170.0 / 255.0, 136.0 / 255.0, 1.0]);
        assert_eq!(encoded[3], [2.0, 3.0, 4.0, 5.0].map(|v| v / 255.0));
        assert_eq!(encoded[4], [229.0, 72.0, 77.0, 255.0].map(|v| v / 255.0));
        assert_eq!(encoded[5..], [[0.0; 4]; 3]);
        assert_eq!(
            inverse([[2.0, 1.0, 0.0], [0.0, 4.0, 0.0], [0.0, 0.0, 8.0]]),
            [[0.5, -0.125, 0.0], [0.0, 0.25, 0.0], [0.0, 0.0, 0.125]]
        );
        assert_eq!(
            inverse([[1.0, 0.0, 0.0], [2.0, 0.0, 0.0], [0.0, 0.0, 1.0]]),
            [[0.0; 3]; 3]
        );
        assert!(SurfaceReads::default().is_flat());
        assert!(
            !SurfaceReads {
                local_view: true,
                ..SurfaceReads::default()
            }
            .is_flat()
        );
    }

    #[test]
    fn blocks_keep_colliding_owners_only_within_each_band() {
        let mut blocks = Blocks::default();
        assert!(blocks.begin(8, true));
        blocks.enter(0);
        blocks.keep(1, 2, 3, [1.0; 3]);
        blocks.keep(2, 2, 3, [2.0; 3]);
        blocks.keep_pixel(7, 1, 4, [7.0; 3]);
        blocks.enter(0);
        assert_eq!(blocks.color(1, 2, 3), Some([1.0; 3]));
        assert_eq!(blocks.color(2, 2, 3), Some([2.0; 3]));
        assert_eq!(blocks.pixel(7, 1, 4), Some([7.0; 3]));
        blocks.enter(1);
        assert_eq!(blocks.color(1, 2, 3), None);
        assert_eq!(blocks.color(2, 2, 3), None);
        assert_eq!(blocks.pixel(7, 1, 4), None);
    }

    #[test]
    fn surface_points_and_block_centers_use_triangle_weights() {
        let binding = MaterialBinding {
            eye: [4.0, 0.0, 0.0],
            local_eye: [0.0, 4.0, 0.0],
            viewport: [8.0, 16.0],
            ..MaterialBinding::default()
        };
        let vertices = [
            Vertex {
                world: [0.0; 3],
                normal: [0.0, 0.0, 2.0],
                color: [0.0; 4],
                glyph: 0,
            },
            Vertex {
                world: [2.0, 0.0, 0.0],
                normal: [0.0, 0.0, 2.0],
                color: [1.0; 4],
                glyph: 1,
            },
            Vertex {
                world: [4.0, 0.0, 0.0],
                normal: [0.0, 0.0, 2.0],
                color: [1.0; 4],
                glyph: 1,
            },
        ];
        let locals = [
            LocalVertex {
                point: [0.0; 3],
                normal: [0.0, 2.0, 0.0],
            },
            LocalVertex {
                point: [0.0, 2.0, 0.0],
                normal: [0.0, 2.0, 0.0],
            },
        ];
        let triangle = Triangle {
            corners: [0, 1, 2],
            weight: [2.0, 1.0, 1.0],
            ..Triangle::default()
        };
        let vertices = [vertices[0], vertices[1], vertices[2], vertices[2]];
        let triangle_pair = [
            triangle,
            Triangle {
                corners: [1, 0, 3],
                ..triangle
            },
        ];
        let fine = Material {
            slot: 0,
            step: 1,
            shared: 8,
            binding,
        };
        let coarse = Material { step: 2, ..fine };
        let frame = Frame {
            size: [8, 16],
            triangles: &triangle_pair,
            vertices: &vertices,
            locals: &locals,
            surface_shaders: &[Some(0)],
            materials: &[coarse],
        };

        assert_eq!(frame.owner(1, 0), Some(0));
        let first = frame.point(0, [0, 0]).unwrap();
        assert_eq!(first.world, [1.5, 0.0, 0.0]);
        assert_eq!(first.screen, [0.0625, 0.03125]);
        let inputs = first.shader_inputs(&binding);
        assert_eq!(inputs.color, [0.5; 4]);
        assert_eq!(inputs.normal, [0.0, 0.0, 1.0, 0.0]);
        assert_eq!(inputs.view, [1.0, 0.0, 0.0, 0.0]);
        assert_eq!(inputs.local_normal, [0.0, 1.0, 0.0, 0.0]);
        assert_eq!(inputs.local_view, [0.0, 1.0, 0.0, 0.0]);
        assert_eq!(binding.uniforms().camera, [4.0, 0.0, 0.0, 1.0]);

        let mut ids = [[0; 4]; 16];
        ids[9] = [1, 1, 0, 0];
        ids[11] = [1, 0, 0, 0];
        let band = Band { ids: &ids, top: 0 };
        assert_eq!(band.middle(&frame, 0, 0, 0, 0, 2), frame.point(0, [1, 1]));
        assert_eq!(band.middle(&frame, 0, 0, 1, 0, 2), frame.point(0, [3, 1]));
        assert_eq!(band.middle(&frame, 2, 0, 0, 0, 2), None);
        assert_eq!(band.middle(&frame, 0, 0, 2, 0, 2), None);
    }
}
