use crate::{EIGHTH, Noise, Ramp, Scene, assert_close, power, side, tone};
use loom_audio_mixer::{BLOCK_FRAMES, Bearing, Clip, Ear, Kind, Listener, Player};
use std::sync::Arc;

const GLIDE_FRAMES: usize = 2_048;

fn follow(low: &mut f32, sample: f32, slope: f32) -> f32 {
    let change = (sample - *low) * (slope / (1.0 + slope));
    let bass = *low + change;
    *low = bass + change;
    bass
}

#[derive(Clone, Copy)]
struct Glide {
    now: f32,
    step: f32,
    goal: f32,
}

impl Glide {
    fn new(now: f32) -> Self {
        let (step, goal) = (0.0, now);
        Self { now, step, goal }
    }

    fn aim(&mut self, goal: f32) {
        let step = (goal - self.now) * (1.0 / GLIDE_FRAMES as f32);
        (self.goal, self.step) = (goal, step);
    }

    fn next(&mut self, left: usize) -> f32 {
        if left > 0 {
            self.now = if left == 1 {
                self.goal
            } else {
                self.now + self.step
            };
        }
        self.now
    }
}

struct PlainEar {
    past: Vec<f32>,
    low: f32,
    delay: Glide,
    shade: Glide,
}

impl PlainEar {
    fn new(ear: Ear) -> Self {
        Self {
            past: vec![0.0; 64],
            low: 0.0,
            delay: Glide::new(ear.delay),
            shade: Glide::new(ear.shade),
        }
    }

    fn hear(&mut self, sample: f32, left: usize) -> f32 {
        let (delay, shade) = (self.delay.next(left), self.shade.next(left));
        self.past.push(sample);
        let whole = delay.ceil();
        let t = whole - delay;
        let place = self.past.len() - 2 - whole as usize;
        let first = self.past[place] * (((2.0 - t) * t - 1.0) * t * 0.5);
        let second = self.past[place + 1] * (((3.0 * t - 5.0) * t * t + 2.0) * 0.5);
        let third = self.past[place + 2] * (((4.0 - 3.0 * t) * t + 1.0) * t * 0.5);
        let fourth = self.past[place + 3] * ((t - 1.0) * t * t * 0.5);
        let heard = (first + second) + (third + fourth);
        let bass = follow(&mut self.low, heard, 343.0 / 0.0875 / 48_000.0);
        bass + (heard - bass) * shade
    }
}

fn place(degrees: f32, distance: f32) -> [f32; 3] {
    let angle = degrees.to_radians();
    [angle.sin() * distance, 0.0, -angle.cos() * distance]
}

fn scene(is_binaural: bool, position: [f32; 3], clip: &Arc<Clip>, loops: bool) -> (Scene, Player) {
    let mut scene = Scene::new();
    let player = scene.player(Kind::Spatial);
    scene.control.set_position(player, position);
    scene.control.set_binaural(player, is_binaural);
    scene.start(player, clip, loops);
    (scene, player)
}

#[test]
fn the_near_ear_hears_first_and_more() {
    let right = Bearing::new([1.0, 0.0, 0.0], &Listener::default());
    assert!(right.right.delay < right.left.delay && right.right.shade > right.left.shade);
    let ahead = Bearing::new([0.0, 0.0, -1.0], &Listener::default());
    let behind = Bearing::new([0.0, 0.0, 1.0], &Listener::default());
    assert_eq!(ahead.left, ahead.right);
    assert_eq!((ahead.rear, behind.rear), (1.0, 0.5));
    let (mut scene, _) = scene(
        true,
        place(90.0, 1.0),
        &Noise::clip(1, 9_600, 1, 48_000),
        true,
    );
    let heard = scene.render(9_600);
    assert!(power(&side(&heard, 1)) > power(&side(&heard, 0)) * 1.5);
}

#[test]
fn blocks_of_any_size_give_the_same_sound() {
    let clip = Noise::clip(7, 7_000, 1, 48_000);
    let play = |size: usize| {
        let (mut scene, player) = scene(false, place(50.0, 1.0), &clip, true);
        let moves = [
            (true, place(50.0, 1.0), 300),
            (true, place(-80.0, 1.0), 1_500),
            (true, place(170.0, 3.0), 4_000),
            (false, place(170.0, 3.0), 256),
            (true, place(170.0, 3.0), 90),
            (false, place(20.0, 1.0), 90),
            (true, place(-130.0, 2.0), 3_000),
        ];
        let mut heard = Vec::new();
        for (is_binaural, position, frames) in moves {
            scene.control.set_binaural(player, is_binaural);
            scene.control.set_position(player, position);
            heard.extend(scene.render_in(frames, size));
        }
        heard
    };
    let whole = play(512);
    for size in [1, 64, 77, 128, 5_000] {
        assert_eq!(play(size), whole, "{size}");
    }
}

#[test]
fn a_group_of_sounds_is_the_sum_of_each_alone() {
    for count in 1..=19 {
        let mut together = Scene::new();
        let mut wanted = vec![[0.0f32; 2]; 3_000];
        for index in 0..count {
            let clip = Noise::clip(index, 1_000 + index as usize * 211, 1, 48_000);
            let position = place(index as f32 * 47.0, 6.0);
            let (mut alone, _) = scene(true, position, &clip, index % 3 == 0);
            for (sum, heard) in wanted.iter_mut().zip(alone.render_in(3_000, 480)) {
                *sum = [sum[0] + heard[0], sum[1] + heard[1]];
            }
            let player = together.player(Kind::Spatial);
            together.control.set_position(player, position);
            together.control.set_binaural(player, true);
            together.start(player, &clip, index % 3 == 0);
        }
        assert_close(&together.render_in(3_000, 480), &wanted, 2e-6);
    }
}

#[test]
fn leaving_binaural_gives_the_exact_panning_again() {
    let clip = Noise::clip(5, 48_000, 1, 48_000);
    let (mut changed, player) = scene(true, place(25.0, 1.0), &clip, false);
    let (mut plain, _) = scene(false, place(25.0, 1.0), &clip, false);
    assert_ne!(changed.render(3_000), plain.render(3_000));
    changed.control.set_binaural(player, false);
    changed.render(3_000);
    plain.render(3_000);
    assert_eq!(changed.render(3_000), plain.render(3_000));
}

#[test]
fn a_jump_to_the_other_side_does_not_click() {
    let clip = tone(1_000.0, 48_000, 48_000);
    let bend = |heard: &[[f32; 2]], ear: usize| {
        let sound = side(heard, ear);
        let turns = 2.0 * (2.0 * std::f32::consts::PI * 1_000.0 / 48_000.0).cos();
        let bends = sound
            .windows(3)
            .map(|three| (three[2] - turns * three[1] + three[0]).abs());
        bends.fold(0.0, f32::max)
    };
    let (mut scene, player) = scene(true, place(90.0, 1.0), &clip, true);
    let mut heard = scene.render_in(4_837, 480);
    scene.control.set_position(player, place(-90.0, 1.0));
    heard.extend(scene.render_in(9_600, 480));
    for ear in 0..2 {
        let bend = bend(&heard[1_000..], ear);
        assert!(bend < 0.003, "{bend}");
    }
}

#[test]
fn silence_after_a_sound_has_no_subnormal_numbers() {
    for degrees in [0.0, 37.0, 90.0, 180.0] {
        let mut samples = vec![0.0; 9_600];
        samples[0] = 0.5;
        let clip = Arc::new(Clip::new(samples, 1, 48_000).unwrap());
        let (mut scene, _) = scene(true, place(degrees, 1.0), &clip, false);
        let heard = scene.render_in(9_600, 480);
        let values = heard.as_flattened();
        assert!(
            !values.iter().any(|value| value.is_subnormal()),
            "{degrees}"
        );
        assert!(values[2_000..].iter().all(|value| value.abs() < 1e-14));
    }
}

#[test]
fn broken_positions_stay_finite_and_recover() {
    let clip = Noise::clip(9, 4_800, 1, 48_000);
    let (mut clean, _) = scene(true, place(30.0, 1.0), &clip, true);
    let (mut hurt, player) = scene(true, place(30.0, 1.0), &clip, true);
    let bad = [
        [f32::NAN, 0.0, 0.0],
        [f32::INFINITY, 0.0, 0.0],
        [0.0, f32::NEG_INFINITY, f32::NAN],
        [f32::MAX; 3],
        [0.0; 3],
    ];
    for position in bad {
        hurt.control.set_position(player, position);
        let listener = Listener {
            position,
            forward: position,
            up: position,
        };
        let mut heard = hurt.render(4_800);
        hurt.control.set_listener(hurt.graph, listener);
        heard.extend(hurt.render(4_800));
        assert!(
            heard.as_flattened().iter().all(|value| value.is_finite()),
            "{position:?}"
        );
        hurt.control.set_position(player, place(30.0, 1.0));
        hurt.control.set_listener(hurt.graph, Listener::default());
        hurt.render(9_600);
        clean.render(19_200);
    }
    assert_close(&hurt.render(4_800), &clean.render(4_800), 1e-4);
}

#[test]
fn both_ears_give_the_samples_of_the_formulas() {
    let mut noise = Noise(11);
    for round in 0..20 {
        let clip = Noise::clip(round, 1 + noise.pick(9_000), 1, 48_000);
        let mut spot = || [(); 3].map(|()| noise.next() * 10.0);
        let bearing = |spot| Bearing::new(spot, &Listener::default());
        let start = spot();
        let (mut scene, player) = scene(true, start, &clip, false);
        scene.control.set_distance(scene.graph, 1.0, 1.0);
        let gain = EIGHTH.cos();
        let mut level = Ramp::new(gain);
        let start = bearing(start);
        let (mut left, mut right) = (PlainEar::new(start.left), PlainEar::new(start.right));
        let (mut rear, mut low, mut gliding, mut place) = (Glide::new(start.rear), 0.0, 0, 0);
        for block in 0..30 {
            if block % 2 == 1 {
                let next = spot();
                scene.control.set_position(player, next);
                let next = bearing(next);
                for (ear, goal) in [(&mut left, next.left), (&mut right, next.right)] {
                    ear.delay.aim(goal.delay);
                    ear.shade.aim(goal.shade);
                }
                rear.aim(next.rear);
                gliding = GLIDE_FRAMES;
            }
            if block > 0 {
                let volume = spot()[0].abs() / 2.0;
                scene.control.set_volume(player, volume);
                level.aim(gain * volume);
            }
            let count = 1 + (spot()[0].abs() * 1_000.0) as usize % BLOCK_FRAMES;
            for (index, heard) in scene.render(count).into_iter().enumerate() {
                let sample = clip.channel(0).get(place).copied().unwrap_or(0.0) + 1e-15;
                let bass = follow(&mut low, sample, (EIGHTH * 4.0 * 4_000.0 / 48_000.0).tan());
                let shelved = bass + (sample - bass) * rear.next(gliding);
                let level = level.next();
                let wanted = [&mut left, &mut right].map(|ear| ear.hear(shelved, gliding) * level);
                assert_eq!(heard, wanted, "round {round}, block {block}, frame {index}");
                gliding = gliding.saturating_sub(1);
                place += 1;
            }
            if place > clip.frames() {
                break;
            }
        }
    }
}
