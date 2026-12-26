use crate::{Noise, Scene, level, loudest};
use loom_audio_mixer::{Control, Kind};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;

#[test]
fn a_growing_room_does_not_change_what_is_heard() {
    let (clip, silence) = (Noise::clip(2, 9_000, 2, 44_100), level(0.0, 100));
    let (mut calm, mut busy) = (Scene::new(), Scene::new());
    calm.playing(Kind::Stereo, &clip, true);
    busy.playing(Kind::Stereo, &clip, true);
    for round in 0..40 {
        for _ in 0..round {
            busy.playing(Kind::Spatial, &silence, true);
        }
        if round % 5 == 0 {
            let graph = busy.control.add_graph();
            busy.control.attach(graph);
        }
        assert_eq!(busy.render(480), calm.render(480), "{round}");
    }
}

#[test]
fn old_handles_do_nothing() {
    let mut scene = Scene::new();
    let clip = level(0.5, 480);
    let old = scene.playing(Kind::Stereo, &clip, true);
    let old_graph = scene.graph;
    scene.control.remove_graph(old_graph);
    assert_eq!(scene.control.add_player(old_graph, Kind::Stereo), None);
    scene.graph = scene.control.add_graph();
    scene.control.attach(scene.graph);
    let new = scene.playing(Kind::Stereo, &clip, true);
    assert_ne!((old, old_graph), (new, scene.graph));
    scene.control.set_volume(old, 0.0);
    scene.control.stop(old);
    scene.control.detach(old_graph);
    scene.start(old, &clip, true);
    assert!(scene.render(480).iter().all(|frame| *frame == [0.5; 2]));
}

#[test]
fn a_removed_graph_gives_its_clips_back() {
    let mut scene = Scene::new();
    let clip = level(0.5, 480);
    for _ in 0..50 {
        scene.playing(Kind::Music, &clip, true);
    }
    assert_eq!(loudest(&scene.render(480)), 1.0);
    scene.control.remove_graph(scene.graph);
    assert_eq!(loudest(&scene.render(480)), 0.0);
    scene.control.collect();
    assert_eq!(Arc::strong_count(&clip), 1);
}

#[test]
fn many_changes_between_two_buffers_count_once() {
    let mut scene = Scene::new();
    let player = scene.playing(Kind::Stereo, &level(1.0, 480), true);
    for step in 0..10_000u16 {
        scene.control.set_volume(player, f32::from(step) / 20_000.0);
        scene.control.set_pan(player, 0.0);
    }
    scene.control.set_volume(player, 0.25);
    assert!(scene.render(480).iter().all(|frame| *frame == [0.25; 2]));
}

#[test]
fn sounds_start_and_end_while_another_thread_renders() {
    let (mut control, mut renderer) = Control::new();
    let clips = [48_000, 44_100].map(|rate| Noise::clip(4, 2_000, 1, rate));
    let is_over = AtomicBool::new(false);
    thread::scope(|scope| {
        let renderer = &mut renderer;
        let is_over = &is_over;
        let hearing = scope.spawn(move || {
            let mut output = [0.0; 960];
            let mut heard = 0;
            while !is_over.load(Ordering::Acquire) || heard == 0 {
                renderer.render(&mut output);
                assert!(output.iter().all(|value| value.abs() <= 1.0));
                heard += usize::from(output.iter().any(|value| *value != 0.0));
            }
        });
        let mut players = Vec::new();
        let graph = control.add_graph();
        control.attach(graph);
        for round in 0..20_000 {
            if round % 200 == 0 {
                players.extend(control.add_player(graph, Kind::Spatial));
            }
            let player = players[round * 7 % players.len()];
            match round % 5 {
                0 => control.load(player, &clips[round % 2], round % 3 == 0, 0.0),
                1 => control.pause(player),
                2 => control.set_binaural(player, round % 4 == 0),
                3 => control.set_rate(player, 1.0 + (round % 9) as f32 * 0.1),
                _ => {}
            }
            control.play(player);
        }
        is_over.store(true, Ordering::Release);
        hearing.join().unwrap();
        control.remove_graph(graph);
    });
    renderer.settle();
    control.collect();
    for clip in clips {
        assert_eq!(Arc::strong_count(&clip), 1);
    }
}
