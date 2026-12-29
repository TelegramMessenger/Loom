use crate::model::{Frame, Trust};

pub fn draws(name: &str) -> bool {
    name.starts_with("frames:") && loom_motion::MediaSource::read(name).is_some()
}

pub fn limit(trust: Trust) -> usize {
    if trust == Trust::App { 64 } else { 8 }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Sides {
    One(f64),
    Two(Option<f64>, Option<f64>),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Place {
    Named(String),
    Rect(Frame),
    Nowhere,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Options {
    pub then: Option<String>,
    pub elevation: f64,
    pub scale: f64,
    pub size: Option<Sides>,
    pub anchor: String,
    pub inset: f64,
    pub duration: Option<f64>,
}

impl Default for Options {
    fn default() -> Self {
        Self { then: None, elevation: 50., scale: 2., size: None, anchor: "center".into(), inset: 0., duration: None }
    }
}

impl Options {
    fn duration(&self, fallback: f64) -> f64 {
        self.duration.unwrap_or(fallback).max(0.)
    }

    fn size(&self, fallback: [f64; 2]) -> [f64; 2] {
        match self.size {
            None => fallback,
            Some(Sides::One(side)) => [side.max(0.); 2],
            Some(Sides::Two(width, height)) => {
                let width = width.unwrap_or(fallback[0]);
                [width.max(0.), height.unwrap_or(width).max(0.)]
            }
        }
    }

    fn center(&self, rect: Frame, right_to_left: bool) -> [f64; 2] {
        let (left, right) = (rect.x, rect.x + rect.width);
        let middle = [rect.x + rect.width / 2., rect.y + rect.height / 2.];
        match self.anchor.as_str() {
            "leading" => [if right_to_left { right - self.inset } else { left + self.inset }, middle[1]],
            "trailing" => [if right_to_left { left + self.inset } else { right - self.inset }, middle[1]],
            "top" => [middle[0], rect.y + self.inset],
            "bottom" => [middle[0], rect.y + rect.height - self.inset],
            _ => middle,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Call {
    pub flies: bool,
    pub name: String,
    pub from: Place,
    pub at: String,
    pub options: Options,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Flight {
    pub from: [f64; 2],
    pub to: [f64; 2],
    pub elevation: f64,
    pub scale: f64,
}

impl Flight {
    const POINTS: usize = 10;

    fn point(&self, index: usize) -> [f64; 2] {
        let ([ax, ay], [bx, by]) = (self.from, self.to);
        let k = index as f64 / (Self::POINTS - 1) as f64;
        let x = ax * (1. - k) + bx * k;
        if (ay - by).abs() < 5. && (ax - bx).abs() < 5. {
            return [x, ay * (1. - k) + by * k];
        }
        let middle = ay + if ay > by { self.elevation } else { -self.elevation };
        [x, ay * 2. * (k - 0.5) * (k - 1.) - middle * 4. * k * (k - 1.) + by * 2. * k * (k - 0.5)]
    }

    pub fn pose(&self, progress: f64) -> ([f64; 2], f64) {
        let place = progress * (Self::POINTS - 1) as f64;
        let leg = (place as usize).min(Self::POINTS - 2);
        let along = place - leg as f64;
        let (a, b) = (self.point(leg), self.point(leg + 1));
        ([a[0] + (b[0] - a[0]) * along, a[1] + (b[1] - a[1]) * along], 1. + (self.scale - 1.) * (1. - (progress * 2. - 1.).abs()))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Plan {
    pub frame: Frame,
    pub duration: f64,
    pub flight: Option<Flight>,
}

fn around([x, y]: [f64; 2], [width, height]: [f64; 2]) -> Frame {
    Frame { x: x - width / 2., y: y - height / 2., width, height }
}

impl Plan {
    fn new(size: [f64; 2], center: [f64; 2], duration: f64, flight: Option<Flight>) -> Option<Self> {
        (size[0] > 0. && size[1] > 0.).then(|| Self { frame: around(center, size), duration, flight })
    }

    pub fn play(target: Frame, options: &Options, right_to_left: bool) -> Option<Self> {
        Self::new(options.size([target.width, target.height]), options.center(target, right_to_left), options.duration(3.), None)
    }

    pub fn fly(start: Frame, target: Frame, options: &Options) -> Option<Self> {
        let duration = options.duration(0.2);
        let middle = |rect: Frame| [rect.x + rect.width / 2., rect.y + rect.height / 2.];
        let flight = Flight { from: middle(start), to: middle(target), elevation: options.elevation, scale: options.scale };
        if duration > 0. { Self::new(options.size([target.width, target.height]), flight.to, duration, Some(flight)) } else { None }
    }

    pub fn frame_at(&self, elapsed: f64) -> Frame {
        let Some(flight) = self.flight.filter(|_| self.duration > 0.) else { return self.frame };
        let (center, scale) = flight.pose((elapsed / self.duration).clamp(0., 1.));
        around(center, [self.frame.width * scale, self.frame.height * scale])
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Running {
    pub number: u64,
    pub name: String,
    pub plan: Plan,
    pub started: f64,
    then: Option<String>,
}

impl Running {
    pub fn new(number: u64, name: &str, plan: Plan, started: f64) -> Self {
        Self { number, name: name.to_owned(), plan, started, then: None }
    }

    pub fn frame_at(&self, now: f64) -> Frame {
        self.plan.frame_at(now - self.started)
    }

    pub fn flies(&self) -> bool {
        self.plan.flight.is_some()
    }
}

#[derive(Default)]
pub(crate) struct Effects {
    running: Vec<Running>,
    ended: Vec<u64>,
    thens: Vec<String>,
    changed: bool,
}

impl Effects {
    pub(crate) fn running(&self) -> &[Running] {
        &self.running
    }

    pub(crate) fn begin(&mut self, call: Call, plan: Option<Plan>, limit: usize, now: f64) {
        match plan.filter(|_| self.running.len() < limit) {
            Some(plan) => {
                self.running.push(Running { number: 0, name: call.name, plan, started: now, then: call.options.then });
                self.changed = true;
            }
            None => self.thens.extend(call.options.then),
        }
    }

    fn end_where(&mut self, mut is_over: impl FnMut(&Running) -> bool) {
        let (over, running) = std::mem::take(&mut self.running).into_iter().partition(|effect| is_over(effect));
        self.running = running;
        for effect in over {
            self.changed = true;
            self.ended.extend((effect.number != 0).then_some(effect.number));
            self.thens.extend(effect.then);
        }
    }

    pub(crate) fn expire(&mut self, now: f64) {
        self.end_where(|effect| now - effect.started >= effect.plan.duration);
    }

    pub(crate) fn number(&mut self, mut begin: impl FnMut(&str, bool) -> u64, mut is_over: impl FnMut(u64) -> bool) {
        for effect in self.running.iter_mut().filter(|effect| effect.number == 0) {
            effect.number = begin(&effect.name, effect.plan.flight.is_some());
        }
        self.end_where(|effect| effect.number == 0 || is_over(effect.number));
    }

    pub(crate) fn take_changed(&mut self) -> bool {
        std::mem::take(&mut self.changed) || self.running.iter().any(Running::flies)
    }

    pub(crate) fn drain(&mut self) -> Vec<u64> {
        self.end_where(|_| true);
        self.thens.clear();
        self.take_ended()
    }

    pub(crate) fn take_ended(&mut self) -> Vec<u64> {
        std::mem::take(&mut self.ended)
    }

    pub(crate) fn take_thens(&mut self) -> Vec<String> {
        std::mem::take(&mut self.thens)
    }

    pub(crate) fn moves(&self, renders_frames: bool) -> bool {
        !self.thens.is_empty() || self.running.iter().any(|effect| renders_frames || effect.plan.flight.is_some())
    }

    pub(crate) fn due(&self) -> Option<f64> {
        self.running.iter().map(|effect| effect.started + effect.plan.duration).reduce(f64::min)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TARGET: Frame = Frame { x: 100., y: 40., width: 30., height: 20. };

    fn call(then: &str) -> Call {
        Call { flies: false, name: "frames:a:once".into(), from: Place::Nowhere, at: "seat".into(), options: Options { then: Some(then.into()), ..Options::default() } }
    }

    #[test]
    fn only_a_frames_name_with_a_known_form_is_the_engines_own() {
        assert!(draws("frames:a:once") && draws("frames:a:loop") && draws("frames:a:still"));
        for name in ["", "sticker", "frames", "lottie:a", "image:a"] {
            assert!(!draws(name), "{name}");
        }
    }

    #[test]
    fn a_played_effect_sits_at_its_anchor_with_its_size_and_three_seconds() {
        let plain = Plan::play(TARGET, &Options::default(), false).unwrap();
        assert_eq!((plain.frame, plain.duration, plain.flight), (TARGET, 3., None));
        let options = |anchor: &str| Options { anchor: anchor.into(), inset: 4., size: Some(Sides::One(10.)), ..Options::default() };
        let x = |anchor: &str, rtl| Plan::play(TARGET, &options(anchor), rtl).unwrap().frame.x + 5.;
        assert_eq!([x("leading", false), x("trailing", false), x("leading", true), x("trailing", true)], [104., 126., 126., 104.]);
        let y = |anchor: &str| Plan::play(TARGET, &options(anchor), false).unwrap().frame.y + 5.;
        assert_eq!([y("top"), y("bottom"), y("center"), y("else")], [44., 56., 50., 50.]);
        let sized = |size| Plan::play(TARGET, &Options { size: Some(size), ..Options::default() }, false).map(|plan| [plan.frame.width, plan.frame.height]);
        assert_eq!(sized(Sides::Two(Some(8.), None)), Some([8., 8.]));
        assert_eq!(sized(Sides::Two(None, Some(6.))), Some([30., 6.]));
        assert_eq!(sized(Sides::Two(None, None)), Some([30., 30.]));
        assert_eq!((sized(Sides::One(0.)), sized(Sides::One(-3.)), sized(Sides::Two(Some(4.), Some(0.)))), (None, None, None));
        let lasting = |duration| Plan::play(TARGET, &Options { duration: Some(duration), ..Options::default() }, false).unwrap().duration;
        assert_eq!([lasting(1.5), lasting(-2.), lasting(f64::NAN)], [1.5, 0., 0.]);
    }

    #[test]
    fn a_flight_bends_away_from_the_target_and_grows_halfway() {
        let start = Frame { x: 0., y: 190., width: 20., height: 20. };
        let plan = Plan::fly(start, TARGET, &Options::default()).unwrap();
        let flight = plan.flight.unwrap();
        assert_eq!((flight.from, flight.to, plan.duration, plan.frame), ([10., 200.], [115., 50.], 0.2, TARGET));
        assert_eq!((flight.pose(0.), flight.pose(1.)), (([10., 200.], 1.), ([115., 50.], 1.)));
        let (middle, scale) = flight.pose(0.5);
        assert_eq!(scale, 2.);
        assert!((middle[0] - 62.5).abs() < 1e-9 && middle[1] > 200., "{middle:?}");
        let down = Flight { from: [0., 0.], to: [100., 100.], elevation: 50., scale: 1. };
        assert!(down.pose(0.5).0[1] < 0.);
        let short = Flight { from: [0., 0.], to: [4., 4.], elevation: 50., scale: 3. };
        assert_eq!(short.pose(0.5), ([2., 2.], 3.));
        let halfway = plan.frame_at(0.1);
        assert_eq!([halfway.width, halfway.height, halfway.x + 30.], [60., 40., middle[0]]);
        assert_eq!((plan.frame_at(-1.), plan.frame_at(9.)), (around([10., 200.], [30., 20.]), TARGET));
        assert_eq!(Plan::fly(start, TARGET, &Options { duration: Some(0.), ..Options::default() }), None);
        assert_eq!(Plan::fly(start, TARGET, &Options { size: Some(Sides::One(0.)), ..Options::default() }), None);
    }

    #[test]
    fn an_effect_ends_by_its_time_or_by_its_number_and_names_its_handler_once() {
        let mut effects = Effects::default();
        let plan = Plan::play(TARGET, &Options::default(), false);
        effects.begin(call("first"), plan, 8, 10.);
        effects.begin(call("second"), plan, 8, 11.);
        assert_eq!((effects.due(), effects.moves(false), effects.moves(true)), (Some(13.), false, true));
        let mut next = 0;
        effects.number(|name, flies| {
            next += 1;
            assert_eq!((name, flies), ("frames:a:once", false));
            next
        }, |_| false);
        effects.number(|_, _| unreachable!(), |_| false);
        assert_eq!(effects.running().iter().map(|effect| effect.number).collect::<Vec<_>>(), [1, 2]);
        effects.expire(12.9);
        assert_eq!((effects.running().len(), effects.take_thens().len()), (2, 0));
        assert!(effects.take_changed() && !effects.take_changed());
        effects.number(|_, _| unreachable!(), |number| number == 2);
        effects.number(|_, _| unreachable!(), |number| number == 2);
        assert!(effects.take_changed() && !effects.take_changed());
        assert_eq!((effects.take_thens(), effects.take_ended(), effects.due()), (vec!["second".to_owned()], vec![2], Some(13.)));
        effects.expire(13.);
        assert!(effects.moves(false));
        assert_eq!((effects.take_thens(), effects.take_ended(), effects.due(), effects.moves(true)), (vec!["first".to_owned()], vec![1], None, false));
    }

    #[test]
    fn an_effect_without_a_plan_a_number_or_a_free_place_only_names_its_handler() {
        let mut effects = Effects::default();
        effects.begin(call("planless"), None, 8, 0.);
        let plan = Plan::play(TARGET, &Options::default(), false);
        for _ in 0..8 {
            effects.begin(call("kept"), plan, limit(Trust::User), 0.);
        }
        effects.begin(call("ninth"), plan, limit(Trust::User), 0.);
        assert_eq!((effects.running().len(), effects.take_thens()), (8, vec!["planless".to_owned(), "ninth".to_owned()]));
        assert_eq!((limit(Trust::App), limit(Trust::User), limit(Trust::Untrusted)), (64, 8, 8));
        let mut asked = 0;
        effects.number(|_, _| {
            asked += 1;
            if asked == 3 { 0 } else { asked }
        }, |_| false);
        assert_eq!((effects.running().len(), effects.take_thens(), effects.take_ended()), (7, vec!["kept".to_owned()], vec![]));
        let flight = Plan::fly(Frame { x: 0., y: 0., width: 2., height: 2. }, TARGET, &Options::default());
        effects.begin(Call { flies: true, ..call("flown") }, flight, 64, 5.);
        assert!(effects.moves(false) && effects.running().last().unwrap().flies());
        assert_eq!(effects.running().last().unwrap().frame_at(5.2), TARGET);
    }
}
