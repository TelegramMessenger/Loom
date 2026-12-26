use crate::{Noise, Scene, level, loudest, power, side, tone};
use loom_audio_mixer::{Clip, Kind, Listener, RAMP_FRAMES, Volumes};
use std::sync::Arc;

#[derive(Clone, Copy)]
struct Ramp {
    now: f32,
    step: f32,
    goal: f32,
    left: usize,
}

impl Ramp {
    fn new(now: f32) -> Self {
        Self {
            now,
            step: 0.0,
            goal: now,
            left: 0,
        }
    }

    fn aim(&mut self, goal: f32) {
        if goal != self.goal {
            let step = (goal - self.now) / RAMP_FRAMES as f32;
            (self.goal, self.step, self.left) = (goal, step, RAMP_FRAMES);
        }
    }

    fn next(&mut self) -> f32 {
        if self.left > 0 {
            self.left -= 1;
            self.now = if self.left == 0 {
                self.goal
            } else {
                self.now + self.step
            };
        }
        self.now
    }
}

#[test]
fn a_sound_plays_on_both_sides_and_ends() {
    let mut scene = Scene::new();
    scene.playing(Kind::Stereo, &tone(440.0, 48_000, 24_000), false);
    let heard = scene.render_in(24_000, 480);
    assert!((power(&side(&heard, 0)) - 0.354).abs() < 0.01);
    assert_eq!(side(&heard, 0), side(&heard, 1));
    assert_eq!(loudest(&scene.render(4_800)), 0.0);
}

#[test]
fn the_mix_is_exactly_the_sum_of_the_sounds() {
    for count in 0..=11 {
        let mut scene = Scene::new();
        let mut voices: Vec<_> = (0..count)
            .map(|index| {
                let (channels, music) = (1 + index % 2, index % 3 == 2);
                let clip = Noise::clip(index as u64, 700 + index * 900, channels, 48_000);
                let kind = if music { Kind::Music } else { Kind::Stereo };
                let player = scene.playing(kind, &clip, index % 4 != 1);
                (player, clip, music, index % 4 != 1, Ramp::new(1.0))
            })
            .collect();
        let mut volumes = [Ramp::new(1.0); 3];
        let mut place = 0;
        for (round, frames) in [480, 1, 480, 700, 37, 1024, 480].into_iter().enumerate() {
            if round % 2 == 1 {
                for (index, voice) in voices.iter_mut().enumerate() {
                    let level = ((index * 5 + round * 3) % 7) as f32 / 6.0;
                    scene.control.set_volume(voice.0, level);
                    voice.4.aim(level);
                }
            }
            if round == 4 {
                let [master, effects, music] = [0.7, 0.3, 0.9];
                let wanted = Volumes {
                    master,
                    effects,
                    music,
                };
                scene.control.set_volumes(scene.graph, wanted);
                for (ramp, goal) in volumes.iter_mut().zip([master, effects, music]) {
                    ramp.aim(goal);
                }
            }
            let heard = scene.render(frames);
            for (index, heard) in heard.into_iter().enumerate() {
                let mut sums = [[0.0; 2]; 2];
                for (_, clip, music, loops, ramp) in &mut voices {
                    let gain = ramp.next();
                    if place < clip.frames() || *loops {
                        for (channel, sum) in sums[usize::from(*music)].iter_mut().enumerate() {
                            let samples = clip.channel(channel.min(clip.channels() - 1));
                            *sum += samples[place % clip.frames()] * gain;
                        }
                    }
                }
                let [master, effects, music] = volumes.each_mut().map(Ramp::next);
                let wanted = [0, 1].map(|side| {
                    let sum: f32 = (sums[0][side] * effects + sums[1][side] * music) * master;
                    sum.clamp(-1.0, 1.0)
                });
                assert_eq!(
                    heard, wanted,
                    "{count} sounds, round {round}, frame {index}"
                );
                place += 1;
            }
        }
    }
}

#[test]
fn volumes_keep_moving_while_nothing_plays() {
    let mut scene = Scene::new();
    let volumes = Volumes {
        master: 0.5,
        effects: 0.25,
        music: 0.0,
    };
    scene.control.set_volumes(scene.graph, volumes);
    assert_eq!(loudest(&scene.render(100)), 0.0);
    scene.playing(Kind::Stereo, &level(1.0, 400), false);
    let (mut master, mut effects) = (Ramp::new(1.0), Ramp::new(1.0));
    master.aim(0.5);
    effects.aim(0.25);
    let wanted: Vec<_> = (0..300).map(|_| effects.next() * master.next()).collect();
    assert_eq!(side(&scene.render(200), 0), wanted[100..]);
    assert_eq!(wanted[299], 0.125);
}

#[test]
fn pan_moves_a_sound_to_one_side() {
    let mut scene = Scene::new();
    let player = scene.player(Kind::Stereo);
    scene.control.set_pan(player, 1.0);
    scene.start(player, &tone(440.0, 48_000, 48_000), false);
    let heard = scene.render(9_600);
    assert_eq!(power(&side(&heard, 0)), 0.0);
    assert!((power(&side(&heard, 1)) - 0.354).abs() < 0.01);
}

#[test]
fn a_placed_sound_follows_the_listener() {
    let mut scene = Scene::new();
    let player = scene.player(Kind::Spatial);
    scene.control.set_position(player, [1.0, 0.0, 0.0]);
    scene.start(player, &tone(440.0, 48_000, 96_000), false);
    let right = scene.render(9_600);
    assert!(power(&side(&right, 1)) > 0.3 && power(&side(&right, 0)) < 0.01);
    let listener = Listener {
        position: [5.0, 0.0, 0.0],
        ..Listener::default()
    };
    scene.control.set_listener(scene.graph, listener);
    scene.render(2_400);
    let left = scene.render(9_600);
    assert!(power(&side(&left, 1)) < 0.01);
    assert!((power(&side(&left, 0)) - 0.354 / 4.0).abs() < 0.01);
}

#[test]
fn many_loud_sounds_stay_in_range() {
    let mut scene = Scene::new();
    let (loud, broken) = (level(0.9, 4_800), level(f32::NAN, 4_800));
    for _ in 0..16 {
        scene.playing(Kind::Stereo, &loud, true);
    }
    assert!(scene.render(4_800).iter().all(|frame| *frame == [1.0; 2]));
    scene.playing(Kind::Stereo, &broken, true);
    assert!(scene.render(4_800).iter().all(|frame| *frame == [-1.0; 2]));
}

#[test]
fn a_graph_is_heard_only_while_it_is_attached() {
    let mut scene = Scene::new();
    let clip = level(0.5, 48_000);
    let quiet = scene.control.add_graph();
    let player = scene.control.add_player(quiet, Kind::Music).unwrap();
    scene.start(player, &clip, true);
    assert_eq!(loudest(&scene.render(480)), 0.0);
    scene.control.attach(quiet);
    assert_eq!(loudest(&scene.render(480)), 0.5);
    scene.control.detach(quiet);
    assert_eq!(loudest(&scene.render(480)), 0.0);
}

#[test]
fn both_channels_of_a_clip_stay_apart() {
    let samples = [[0.25; 960], [-0.5; 960]].concat();
    let clip = Arc::new(Clip::new(samples, 2, 48_000).unwrap());
    let mut scene = Scene::new();
    scene.playing(Kind::Stereo, &clip, false);
    let heard = scene.render(960);
    assert!(heard.iter().all(|frame| *frame == [0.25, -0.5]));
    let mut scene = Scene::new();
    scene.playing(Kind::Spatial, &clip, false);
    let heard = scene.render(960);
    let wanted = -0.125 * std::f32::consts::FRAC_1_SQRT_2;
    assert!(
        heard
            .as_flattened()
            .iter()
            .all(|value| (value - wanted).abs() < 1e-6)
    );
}
