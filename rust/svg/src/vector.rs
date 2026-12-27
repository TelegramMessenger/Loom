#[derive(Debug, Clone, Copy)]
pub struct Limits {
    pub max_nodes: usize,
    pub max_points: usize,
    pub max_stops: usize,
    pub max_depth: usize,
    pub max_gradients: usize,
    pub max_clips: usize,
    pub max_dash: usize,
    pub max_source_bytes: usize,
    pub max_use_depth: usize,
}

impl Limits {
    pub const APP: Self = Self {
        max_nodes: 50_000,
        max_points: 1_000_000,
        max_stops: 256,
        max_depth: 48,
        max_gradients: 4_096,
        max_clips: 4_096,
        max_dash: 32,
        max_source_bytes: 8 << 20,
        max_use_depth: 8,
    };
    pub const UNTRUSTED: Self = Self {
        max_nodes: 2_000,
        max_points: 40_000,
        max_stops: 32,
        max_depth: 24,
        max_gradients: 256,
        max_clips: 128,
        max_dash: 16,
        max_source_bytes: 256 << 10,
        max_use_depth: 4,
    };
    pub const SKIN_ICON: Self = Self {
        max_nodes: 256,
        max_points: 8_192,
        max_stops: 16,
        max_depth: 12,
        max_gradients: 16,
        max_clips: 16,
        max_dash: 8,
        max_source_bytes: 32 << 10,
        max_use_depth: 2,
    };
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Verb {
    Move,
    Line,
    Quad,
    Cubic,
    Close,
}

impl Verb {
    pub fn from_byte(byte: u8) -> Option<Self> {
        [Self::Move, Self::Line, Self::Quad, Self::Cubic, Self::Close]
            .get(usize::from(byte))
            .copied()
    }

    pub fn point_count(self) -> usize {
        match self {
            Self::Move | Self::Line => 1,
            Self::Quad => 2,
            Self::Cubic => 3,
            Self::Close => 0,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Paint {
    None,
    Color(u32),
    Current,
    Gradient(i32),
}

impl Paint {
    pub fn is_none(self) -> bool {
        self == Self::None
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Node {
    pub group: bool,
    pub end: i32,
    pub transform: i32,
    pub opacity: f32,
    pub clip: i32,
    pub verb_start: i32,
    pub verb_count: i32,
    pub point_start: i32,
    pub fill: Paint,
    pub fill_opacity: f32,
    pub even_odd: bool,
    pub stroke: Paint,
    pub stroke_opacity: f32,
    pub stroke_width: f32,
    pub cap: u8,
    pub join: u8,
    pub miter: f32,
    pub dash_start: i32,
    pub dash_count: i32,
    pub dash_offset: f32,
    pub effect: i32,
}

impl Default for Node {
    fn default() -> Self {
        Self {
            group: false,
            end: 0,
            transform: -1,
            opacity: 1.0,
            clip: -1,
            verb_start: 0,
            verb_count: 0,
            point_start: 0,
            fill: Paint::Color(0x0000_00ff),
            fill_opacity: 1.0,
            even_odd: false,
            stroke: Paint::None,
            stroke_opacity: 1.0,
            stroke_width: 1.0,
            cap: 0,
            join: 0,
            miter: 4.0,
            dash_start: 0,
            dash_count: 0,
            dash_offset: 0.0,
            effect: -1,
        }
    }
}

impl Node {
    pub fn group() -> Self {
        Self {
            group: true,
            ..Self::default()
        }
    }

    pub fn verbs(&self) -> std::ops::Range<usize> {
        self.verb_start as usize..(self.verb_start + self.verb_count) as usize
    }
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Gradient {
    pub radial: bool,
    pub user_space: bool,
    pub spread: u8,
    pub transform: i32,
    pub coords: Vec<f32>,
    pub offsets: Vec<f32>,
    pub colors: Vec<u32>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Clip {
    pub user_space: bool,
    pub transform: i32,
    pub start: i32,
    pub end: i32,
}

impl Default for Clip {
    fn default() -> Self {
        Self {
            user_space: true,
            transform: -1,
            start: 0,
            end: 0,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Shadow {
    pub dx: f32,
    pub dy: f32,
    pub blur: f32,
    pub color: u32,
    pub inner: bool,
    pub solid: bool,
    pub cut_out: bool,
}

impl Default for Shadow {
    fn default() -> Self {
        Self {
            dx: 0.0,
            dy: 0.0,
            blur: 0.0,
            color: 0x0000_00ff,
            inner: false,
            solid: false,
            cut_out: false,
        }
    }
}

pub const MAX_SHADOWS: usize = 8;
const MAX_BLUR: f32 = 1e4;

#[derive(Debug, Clone, PartialEq)]
pub struct Effect {
    pub blur: f32,
    pub linear: bool,
    pub draws_source: bool,
    pub shadows: Vec<Shadow>,
}

impl Default for Effect {
    fn default() -> Self {
        Self {
            blur: 0.0,
            linear: false,
            draws_source: true,
            shadows: Vec::new(),
        }
    }
}

impl Effect {
    pub fn largest_area(&self) -> usize {
        let work = 1 + self.shadows.len() + if self.blur > 0.0 { 3 } else { 0 };
        3_145_728.min((1 << 24) / work)
    }

    fn is_valid(&self) -> bool {
        let in_range = |blur: f32| blur.is_finite() && (0.0..=MAX_BLUR).contains(&blur);
        in_range(self.blur)
            && self.shadows.len() <= MAX_SHADOWS
            && self
                .shadows
                .iter()
                .all(|s| in_range(s.blur) && s.dx.abs() < 1e6 && s.dy.abs() < 1e6)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Content {
    pub width: f32,
    pub height: f32,
    pub view_box: [f32; 4],
    pub align: u8,
    pub slice: bool,
    pub nodes: Vec<Node>,
    pub clip_nodes: Vec<Node>,
    pub verbs: Vec<u8>,
    pub points: Vec<f32>,
    pub transforms: Vec<f32>,
    pub dashes: Vec<f32>,
    pub gradients: Vec<Gradient>,
    pub clips: Vec<Clip>,
    pub effects: Vec<Effect>,
}

impl Default for Content {
    fn default() -> Self {
        Self {
            width: 0.0,
            height: 0.0,
            view_box: [0.0; 4],
            align: 5,
            slice: false,
            nodes: Vec::new(),
            clip_nodes: Vec::new(),
            verbs: Vec::new(),
            points: Vec::new(),
            transforms: Vec::new(),
            dashes: Vec::new(),
            gradients: Vec::new(),
            clips: Vec::new(),
            effects: Vec::new(),
        }
    }
}

fn coordinate(value: f32) -> bool {
    value.abs() < 1e7
}

impl Content {
    pub fn steps(&self, node: &Node, mut visit: impl FnMut(Verb, &[f32])) {
        let mut next = node.point_start as usize;
        for i in node.verbs() {
            let Some(verb) = self.verbs.get(i).copied().and_then(Verb::from_byte) else {
                return;
            };
            let end = next + verb.point_count() * 2;
            let Some(points) = self.points.get(next..end) else {
                return;
            };
            visit(verb, points);
            next = end;
        }
    }

    pub fn validate(&self, limits: &Limits) -> Result<(), &'static str> {
        let require = |good: bool, problem: &'static str| if good { Ok(()) } else { Err(problem) };
        require(
            self.view_box.iter().all(|&v| coordinate(v))
                && self.view_box[2] > 0.0
                && self.view_box[3] > 0.0,
            "bad viewBox",
        )?;
        let size = |v: f32| v.is_finite() && (0.0..=100_000.0).contains(&v);
        require(size(self.width) && size(self.height), "bad size")?;
        require(self.align <= 9, "bad alignment")?;
        require(
            self.nodes.len() + self.clip_nodes.len() <= limits.max_nodes,
            "too many elements",
        )?;
        require(
            self.points.len() / 2 <= limits.max_points
                && self.points.len().is_multiple_of(2)
                && self.verbs.len() <= limits.max_points * 2,
            "too many path points",
        )?;
        require(
            self.gradients.len() <= limits.max_gradients && self.clips.len() <= limits.max_clips,
            "too many paint servers",
        )?;
        require(
            self.transforms.len().is_multiple_of(6)
                && self.transforms.len() / 6
                    <= limits.max_nodes + limits.max_gradients + limits.max_clips,
            "bad transforms",
        )?;
        require(
            self.points
                .iter()
                .fold(true, |good, &v| good & coordinate(v)),
            "bad coordinate",
        )?;
        require(
            self.transforms.iter().all(|&v| coordinate(v)),
            "bad transform",
        )?;
        require(
            self.dashes
                .iter()
                .all(|&v| v.is_finite() && (0.0..1e7).contains(&v)),
            "bad dash",
        )?;
        require(
            self.verbs.iter().all(|&v| v <= Verb::Close as u8),
            "bad path verb",
        )?;
        let transform_count = (self.transforms.len() / 6) as i32;
        for g in &self.gradients {
            require(
                g.coords.len() == if g.radial { 6 } else { 4 }
                    && g.coords.iter().all(|&v| coordinate(v)),
                "bad gradient",
            )?;
            require(
                g.offsets.len() == g.colors.len()
                    && g.offsets.len() >= 2
                    && g.offsets.len() <= limits.max_stops,
                "bad gradient stops",
            )?;
            let mut last = 0.0;
            for &offset in &g.offsets {
                require(
                    offset.is_finite() && offset >= last && offset <= 1.0,
                    "bad gradient offset",
                )?;
                last = offset;
            }
            require(
                g.spread <= 2 && g.transform < transform_count,
                "bad gradient",
            )?;
        }
        for c in &self.clips {
            require(
                c.start >= 0
                    && c.start <= c.end
                    && c.end as usize <= self.clip_nodes.len()
                    && c.transform < transform_count,
                "bad clip",
            )?;
        }
        require(
            self.effects.len() <= limits.max_clips && self.effects.iter().all(Effect::is_valid),
            "bad effect",
        )?;
        let mut budget = (limits.max_points * 2) as i64;
        self.check(&self.clip_nodes, false, limits, &mut budget)?;
        self.check(&self.nodes, true, limits, &mut budget)
    }

    fn check(
        &self,
        list: &[Node],
        nested: bool,
        limits: &Limits,
        budget: &mut i64,
    ) -> Result<(), &'static str> {
        let require = |good: bool, problem: &'static str| if good { Ok(()) } else { Err(problem) };
        let mut ends: Vec<i32> = Vec::new();
        let transform_count = (self.transforms.len() / 6) as i32;
        for (i, n) in list.iter().enumerate() {
            let index = i as i32;
            while ends.last().is_some_and(|&last| last <= index) {
                ends.pop();
            }
            require(
                n.transform < transform_count
                    && n.opacity.is_finite()
                    && (0.0..=1.0).contains(&n.opacity),
                "bad node",
            )?;
            require(
                n.clip < self.clips.len() as i32 && (nested || n.clip < 0),
                "bad clip reference",
            )?;
            require(
                n.effect < self.effects.len() as i32 && (n.group || n.effect < 0),
                "bad effect reference",
            )?;
            if n.group {
                require(
                    nested
                        && n.end > index
                        && n.end <= ends.last().copied().unwrap_or(list.len() as i32),
                    "bad group",
                )?;
                ends.push(n.end);
                require(ends.len() <= limits.max_depth, "drawing nested too deeply")?;
                continue;
            }
            require(n.end == index + 1, "bad shape")?;
            require(
                n.verb_start >= 0
                    && n.verb_count >= 0
                    && n.point_start >= 0
                    && n.verb_start as usize + n.verb_count as usize <= self.verbs.len(),
                "bad path range",
            )?;
            *budget -= i64::from(n.verb_count);
            require(*budget >= 0, "too many path references")?;
            let mut need = 0;
            for (k, &verb) in self.verbs[n.verbs()].iter().enumerate() {
                require(
                    k != 0 || verb == Verb::Move as u8,
                    "path must start with a move",
                )?;
                need += Verb::from_byte(verb).map_or(0, Verb::point_count);
            }
            require(
                n.point_start as usize + need * 2 <= self.points.len(),
                "path past its points",
            )?;
            for paint in [n.fill, n.stroke] {
                if let Paint::Gradient(g) = paint {
                    require(
                        g >= 0 && g < self.gradients.len() as i32,
                        "bad paint reference",
                    )?;
                }
            }
            require(
                n.fill_opacity.is_finite()
                    && n.stroke_opacity.is_finite()
                    && n.stroke_width.is_finite()
                    && (0.0..1e6).contains(&n.stroke_width)
                    && n.miter.is_finite()
                    && (1.0..1e4).contains(&n.miter)
                    && n.dash_offset.is_finite()
                    && n.dash_offset.abs() < 1e7,
                "bad stroke",
            )?;
            require(n.cap <= 2 && n.join <= 2, "bad stroke style")?;
            require(
                n.dash_start >= 0
                    && n.dash_count >= 0
                    && n.dash_count as usize <= limits.max_dash
                    && n.dash_start as usize + n.dash_count as usize <= self.dashes.len(),
                "bad dash range",
            )?;
        }
        Ok(())
    }

    pub fn encoded(&self) -> Vec<u8> {
        let mut out = Writer(Vec::with_capacity(
            32 + self.verbs.len()
                + (self.points.len() + self.transforms.len() + self.dashes.len()) * 4
                + (self.nodes.len() + self.clip_nodes.len()) * 24,
        ));
        out.u8(0);
        out.float(self.width);
        out.float(self.height);
        self.view_box.iter().for_each(|&v| out.float(v));
        out.u8(self.align);
        out.u8(u8::from(self.slice));
        out.uint(self.verbs.len() as i64);
        out.0.extend_from_slice(&self.verbs);
        out.floats(&self.points);
        out.floats(&self.transforms);
        if self.effects.is_empty() {
            out.floats(&self.dashes);
        } else {
            out.floats(&[self.dashes.as_slice(), &self.packed_effects()].concat());
        }
        out.uint(self.gradients.len() as i64);
        for g in &self.gradients {
            out.u8(u8::from(g.radial) | u8::from(g.user_space) << 1 | g.spread << 2);
            out.uint(i64::from(g.transform) + 1);
            g.coords.iter().for_each(|&v| out.float(v));
            out.uint(g.offsets.len() as i64);
            for (&offset, &color) in g.offsets.iter().zip(&g.colors) {
                out.float(offset);
                out.u32(color);
            }
        }
        out.uint(self.clips.len() as i64);
        for k in &self.clips {
            out.u8(u8::from(k.user_space));
            out.uint(i64::from(k.transform) + 1);
            out.uint(i64::from(k.start));
            out.uint(i64::from(k.end));
        }
        out.nodes(&self.clip_nodes);
        out.nodes(&self.nodes);
        out.0
    }

    fn packed_effects(&self) -> Vec<f32> {
        let mut out = vec![self.effects.len() as f32];
        let signed = |v: f32| {
            let part = |v: f32| if 0.0 >= v { 0.0 } else { v };
            [part(v), part(-v)]
        };
        for effect in &self.effects {
            out.extend([
                effect.blur,
                f32::from(u8::from(effect.linear) + 2 * u8::from(effect.draws_source)),
                effect.shadows.len() as f32,
            ]);
            for shadow in &effect.shadows {
                out.extend(signed(shadow.dx));
                out.extend(signed(shadow.dy));
                out.extend([
                    shadow.blur,
                    (shadow.color >> 16) as f32,
                    (shadow.color & 0xffff) as f32,
                ]);
                out.push(f32::from(
                    u8::from(shadow.inner)
                        + 2 * u8::from(shadow.solid)
                        + 4 * u8::from(shadow.cut_out),
                ));
            }
        }
        let used: Vec<(usize, i32)> = self
            .nodes
            .iter()
            .enumerate()
            .filter(|(_, n)| n.effect >= 0)
            .map(|(i, n)| (i, n.effect))
            .collect();
        out.push(used.len() as f32);
        for (index, effect) in used {
            out.extend([index as f32, effect as f32]);
        }
        out.push(out.len() as f32);
        out.extend([8_675_309.0, 4_242_421.0]);
        out
    }
}

struct Writer(Vec<u8>);

impl Writer {
    fn u8(&mut self, v: u8) {
        self.0.push(v);
    }

    fn uint(&mut self, v: i64) {
        let mut x = v.max(0) as u64;
        while x >= 0x80 {
            self.0.push((x & 0x7f) as u8 | 0x80);
            x >>= 7;
        }
        self.0.push(x as u8);
    }

    fn float(&mut self, f: f32) {
        self.0.extend_from_slice(&f.to_bits().to_le_bytes());
    }

    fn floats(&mut self, list: &[f32]) {
        self.uint(list.len() as i64);
        list.iter().for_each(|&f| self.float(f));
    }

    fn u32(&mut self, v: u32) {
        self.0.extend_from_slice(&v.to_be_bytes());
    }

    fn paint(&mut self, p: Paint) {
        match p {
            Paint::None => self.u8(0),
            Paint::Color(c) => {
                self.u8(1);
                self.u32(c);
            }
            Paint::Current => self.u8(2),
            Paint::Gradient(g) => {
                self.u8(3);
                self.uint(i64::from(g));
            }
        }
    }

    fn nodes(&mut self, list: &[Node]) {
        self.uint(list.len() as i64);
        for (index, n) in list.iter().enumerate() {
            self.u8(u8::from(n.group) | u8::from(n.even_odd) << 1);
            self.uint(i64::from(n.transform) + 1);
            self.float(n.opacity);
            self.uint(i64::from(n.clip) + 1);
            if n.group {
                self.uint(i64::from(n.end) - index as i64);
                continue;
            }
            self.uint(i64::from(n.verb_start));
            self.uint(i64::from(n.verb_count));
            self.uint(i64::from(n.point_start));
            self.paint(n.fill);
            self.float(n.fill_opacity);
            self.paint(n.stroke);
            if n.stroke.is_none() {
                continue;
            }
            self.float(n.stroke_opacity);
            self.float(n.stroke_width);
            self.u8(n.cap | n.join << 4);
            self.float(n.miter);
            self.uint(i64::from(n.dash_start));
            self.uint(i64::from(n.dash_count));
            self.float(n.dash_offset);
        }
    }
}
