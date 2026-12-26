use crate::{Noise, Scene, assert_close, power, side, tone};
use loom_audio_mixer::{Bearing, Clip, Kind, Listener, Player};
use std::sync::Arc;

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
