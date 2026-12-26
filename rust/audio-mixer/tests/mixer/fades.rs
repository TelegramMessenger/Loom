use crate::{Noise, Scene, level, loudest, side, steepest, tone};
use loom_audio_mixer::{Kind, RAMP_FRAMES};
use std::f32::consts::PI;
use std::sync::Arc;

const KINDS: [(Kind, bool); 4] = [
    (Kind::Stereo, false),
    (Kind::Music, false),
    (Kind::Spatial, false),
    (Kind::Spatial, true),
];
const SMOOTH: f32 = 0.5 * 2.0 * PI * 300.0 / 48_000.0 + 0.5 / RAMP_FRAMES as f32;

#[test]
fn pause_resume_a_new_clip_and_stop_do_not_click() {
    for (kind, is_binaural) in KINDS {
        let mut scene = Scene::new();
        let clip = tone(300.0, 48_000, 48_000);
        let player = scene.player(kind);
        scene.control.set_binaural(player, is_binaural);
        scene.start(player, &clip, true);
        let mut heard = scene.render(1_003);
        scene.control.pause(player);
        heard.extend(scene.render(1_200));
        assert!(loudest(&heard[heard.len() - 480..]) < 1e-6, "{kind:?}");
        scene.control.play(player);
        heard.extend(scene.render(1_037));
        scene.control.stop(player);
        heard.extend(scene.render(1_200));
        assert!(loudest(&heard[heard.len() - 480..]) < 1e-6, "{kind:?}");
        let steepest = steepest(&side(&heard, 0)).max(steepest(&side(&heard, 1)));
        assert!(steepest < SMOOTH * 1.1, "{kind:?} {is_binaural} {steepest}");
    }
}

#[test]
fn a_stop_reaches_silence_after_one_ramp() {
    let mut scene = Scene::new();
    let player = scene.playing(Kind::Stereo, &level(0.5, 48_000), true);
    assert_eq!(scene.render(480)[479], [0.5; 2]);
    scene.control.stop(player);
    let heard = scene.render(480);
    assert!(heard[RAMP_FRAMES - 2][0] > 0.0);
    assert!(
        heard[RAMP_FRAMES - 1..]
            .iter()
            .all(|frame| *frame == [0.0; 2])
    );
    assert!(heard.windows(2).all(|pair| pair[1][0] <= pair[0][0]));
}

#[test]
fn a_stop_near_the_end_fades_in_the_frames_that_are_left() {
    for left in [1, 7, 100, RAMP_FRAMES - 1] {
        let mut scene = Scene::new();
        let player = scene.playing(Kind::Music, &level(0.5, 2_000), false);
        scene.render(2_000 - left);
        scene.control.stop(player);
        let heard = side(&scene.render(300), 0);
        assert!(
            steepest(&heard[..left]) <= 0.5 / left as f32 * 1.001,
            "{left}"
        );
        assert_eq!(heard[left - 1..], vec![0.0; 301 - left], "{left}");
    }
}

#[test]
fn a_resumed_sound_goes_on_at_the_same_place() {
    for rate in [48_000, 44_100] {
        for loops in [false, true] {
            let clip = Noise::clip(3, 9_000, 1, rate);
            let (mut paused, mut whole) = (Scene::new(), Scene::new());
            let player = paused.playing(Kind::Music, &clip, loops);
            whole.playing(Kind::Music, &clip, loops);
            paused.render(3_000);
            whole.render(3_000);
            paused.control.pause(player);
            paused.render(700);
            paused.control.play(player);
            let (heard, wanted) = (paused.render(7_000), whole.render(7_000));
            assert_eq!(
                heard[RAMP_FRAMES..],
                wanted[RAMP_FRAMES..],
                "{rate} {loops}"
            );
        }
    }
}

#[test]
fn a_pause_that_ends_at_once_is_not_heard() {
    let clip = level(0.5, 9_000);
    let mut scene = Scene::new();
    let player = scene.playing(Kind::Music, &clip, true);
    scene.render(1_000);
    scene.control.pause(player);
    scene.control.play(player);
    let heard = side(&scene.render(1_000), 0);
    assert!(heard.iter().all(|value| (value - 0.5).abs() < 1e-5));
}

#[test]
fn ended_sounds_give_their_clips_back() {
    let clip = level(0.5, 48_000);
    let mut scene = Scene::new();
    let player = scene.playing(Kind::Stereo, &clip, true);
    scene.render(480);
    for _ in 0..20 {
        scene.start(player, &clip, true);
        scene.render(16);
    }
    assert!(Arc::strong_count(&clip) > 10);
    scene.control.stop(player);
    scene.render(480);
    scene.control.collect();
    assert_eq!(Arc::strong_count(&clip), 1);
}

#[test]
fn an_output_that_starts_again_does_not_play_an_old_end() {
    let clip = level(0.5, 48_000);
    let mut scene = Scene::new();
    let (first, second) = (scene.player(Kind::Stereo), scene.player(Kind::Stereo));
    scene.start(first, &clip, true);
    scene.render(480);
    scene.control.stop(first);
    scene.control.interrupt();
    assert_eq!(loudest(&scene.render(480)), 0.0);
    scene.start(second, &clip, true);
    scene.render(480);
    scene.control.interrupt();
    let heard = side(&scene.render(480), 0);
    assert!(heard[0] < 0.01 && steepest(&heard) < 0.01 && heard[479] == 0.5);
}

#[test]
fn a_device_that_does_not_render_still_frees_the_ends() {
    let clip = level(0.5, 48_000);
    let mut scene = Scene::new();
    let player = scene.playing(Kind::Stereo, &clip, true);
    scene.render(480);
    scene.control.stop(player);
    scene.renderer.settle();
    scene.control.collect();
    assert_eq!(Arc::strong_count(&clip), 1);
}
