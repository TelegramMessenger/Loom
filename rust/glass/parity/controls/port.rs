#[allow(dead_code)]
#[path = "../../src/controls.rs"]
mod controls;

use controls::*;

fn emit(key: &str, values: &[f64]) {
    let values: Vec<_> = values
        .iter()
        .map(|value| format!("{:x}", value.to_bits()))
        .collect();
    println!("{key} {}", values.join(" "));
}

fn rect(r: Rect) -> [f64; 4] {
    [r.origin[0], r.origin[1], r.size[0], r.size[1]]
}

fn flag(value: bool) -> f64 {
    f64::from(u8::from(value))
}

fn press(s: PressState) -> [f64; 10] {
    [
        s.scale,
        s.glow_center[0],
        s.glow_center[1],
        s.glow_size,
        s.glow_base_size,
        s.glow_limit,
        flag(s.glow_is_white),
        s.glow_opacity,
        s.big_glow_opacity,
        flag(s.active),
    ]
}

fn lens_state(s: LensState) -> Vec<f64> {
    rect(s.rect)
        .into_iter()
        .chain([
            s.p,
            s.label_scale(),
            flag(s.lifted),
            s.selected as f64,
            flag(s.animating),
            s.pill_layers as f64,
            flag(s.clones_grouped),
            s.lens_scale[0],
            s.lens_scale[1],
        ])
        .chain(press(s.platter))
        .collect()
}

fn modes(mask: usize) -> [bool; 3] {
    [mask & 1 != 0, mask & 2 != 0, mask & 4 != 0]
}

fn main() {
    let mut seed = 0x5a17_2026_u64;
    let mut random = || {
        seed = seed
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        (seed >> 40) as f64 / 16_777_216.0
    };
    let springs = [
        Spring::LIFT,
        Spring::DROP,
        Spring::MOVE,
        Spring::FLEX_PRESS,
        Spring::PLATTER_PRESS,
        Spring::GLOW_RELEASE,
        Spring::new(0.16, 1.0),
        Spring::new(0.16, 1.0 - 1e-9),
        Spring::new(0.16, 1.0 + 1e-9),
    ];
    for (i, spring) in springs.into_iter().enumerate() {
        emit(
            &format!("parameters/{i}"),
            &[spring.omega0(), spring.stiffness(), spring.damping()],
        );
        for (j, t) in [-1.0, -0.0, 0.0, 0.0005, 1.0 / 300.0, 0.25, 1.0, 5.0, 20.0]
            .into_iter()
            .enumerate()
        {
            emit(&format!("spring/{i}/{j}"), &spring.evaluate(-2.5, 0.75, t));
        }
        emit(
            &format!("settle/{i}"),
            &[spring.settle_time(-2.5, 0.75, 0.001)],
        );
    }
    for i in 0..512 {
        let w = 30.0 + 301.0 * random();
        let d = 30.0 * random() - 15.0;
        let v = 80.0 * random() - 40.0;
        let t = random() * 2.0;
        let spring = if i % 2 == 0 {
            Spring::flex(w)
        } else {
            springs[i % springs.len()]
        };
        let [e, velocity] = spring.evaluate(d, v, t);
        emit(
            &format!("random-spring/{i}"),
            &[e, velocity, spring.settle_time(d, v, 0.0001)],
        );
        let color = [random(), random(), random(), random()];
        let [dark, clear, key_window] = modes(i);
        emit(
            &format!("random-tint/{i}"),
            &Tint::matrix(&color, dark, clear, key_window),
        );
    }
    let colors: [&[f64]; 11] = [
        &[],
        &[0.0],
        &[0.0, 0.0],
        &[0.0, 0.0, 0.0],
        &[1.0, 1.0, 1.0],
        &[0.5, 0.5, 0.5, 0.0],
        &[0.2, 0.2, 0.20034, 1.0],
        &[0.2, 0.2, 0.20036, 1.0],
        &[-1.0, 2.0, 0.0, 0.5],
        &[0.0, -0.0, 0.0, 0.0],
        &[-0.0, 0.0, 0.0, 0.0],
    ];
    for (i, color) in colors.into_iter().enumerate() {
        for mask in 0..8 {
            let [dark, clear, key_window] = modes(mask);
            emit(
                &format!("tint/{i}/{mask}"),
                &Tint::matrix(color, dark, clear, key_window),
            );
        }
    }

    let mut value = SpringValue::new(0.0, Spring::MOVE);
    value.retarget(10.0, Spring::MOVE, 1.0, 1.0 / 300.0);
    value.end(0.06);
    for (i, t) in [0.999, 1.0, 1.001, 1.003, 1.004, 1.05, 1.061, 2.0]
        .into_iter()
        .enumerate()
    {
        emit(
            &format!("value/{i}"),
            &[
                value.value(t, None),
                value.raw_value(t, None),
                value.velocity(t),
                value.value(t, Some(2)),
                value.raw_value(t, Some(20)),
                flag(value.ended(t, None)),
                flag(value.ended(t, Some(20))),
            ],
        );
    }

    let sizes = [
        SegmentSize::ExtraLarge,
        SegmentSize::Large,
        SegmentSize::Regular,
    ];
    for (i, size) in sizes.into_iter().enumerate() {
        let l = Layout::new(&[8.6, 49.4, 117.2], size);
        emit(
            &format!("layout/{i}"),
            &[l.control_size.as_slice(), l.text_widths.as_slice()].concat(),
        );
        for j in 0..l.count() {
            let fields = [
                rect(l.pill_frames[j]).as_slice(),
                rect(l.slot_frame(j).unwrap()).as_slice(),
                rect(l.label_text_box(j).unwrap()).as_slice(),
                l.clone_anchor(j).unwrap().as_slice(),
            ]
            .concat();
            emit(&format!("geometry/{i}/{j}"), &fields);
            for k in 0..l.count() {
                let r = l.pressed_frame(j, k).unwrap();
                emit(
                    &format!("pressed-frame/{i}/{j}/{k}"),
                    &[rect(r), rect(l.lifted(r))].concat(),
                );
            }
        }
    }
    let lens_rects = [
        [0.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, 10.0, 12.0],
        [-1000.0, -1000.0, 20.0, 21.0],
        [14.5, 7.25, 42.5, 50.0],
        [90.0, 98.0, -5.0, -4.0],
        [50.0, 60.0, 36.0, 36.0],
    ];
    for (i, [x, y, w, h]) in lens_rects.into_iter().enumerate() {
        let r = Rect::new(x, y, w, h);
        for (j, k) in [0.0, 1.0, 1.25, 2.0, 3.0, 8.0].into_iter().enumerate() {
            let canvas = [128.0, 160.0];
            let a = Press::lens_source_size(r, k);
            let b = Press::tab_lens_source_size(r, None, canvas, k);
            let c = Press::tab_lens_source_size(r, Some([0.0, 0.0, 0.4, 1.35]), canvas, k);
            emit(&format!("source-size/{i}/{j}"), &[a, b, c].concat());
        }
    }
    for (i, w) in [0.0, 40.0, 100.0, 100.0001, 151.5, 225.0, 225.0001, 1000.0]
        .into_iter()
        .enumerate()
    {
        let [little, big] = Press::glow_levels(w);
        let [sigma, amplitude] = Press::little_glow_shadow(w);
        emit(
            &format!("glow/{i}"),
            &[
                little,
                big,
                sigma,
                amplitude,
                Press::glow_side(w, 60.0),
                Press::pressed_scale(w, 110.0),
                Press::release_cutoff(w).unwrap_or(0.0),
            ],
        );
    }

    let frames: Vec<_> = (0..20).map(|i| 1.0 + f64::from(i) * 0.00625).collect();
    let exclusions: [&[usize]; 5] = [&[], &[6], &[6, 7], &[9], &[5]];
    for (i, lost) in exclusions.into_iter().enumerate() {
        let available: Vec<_> = frames
            .iter()
            .enumerate()
            .filter_map(|(j, &t)| (!lost.contains(&j)).then_some(t))
            .collect();
        let grid = FrameGrid::from_targets(&available).unwrap();
        emit(
            &format!("grid/{i}"),
            &[
                grid.origin,
                grid.period,
                grid.target(frames[4] + 0.0006, 2),
                grid.delivered_target(frames[4] + 0.0006, 2),
                grid.frame_before(frames[6]),
                grid.frame_after(frames[6]),
            ],
        );
    }

    let mut grid = FrameGrid::new(1.0, 0.00625);
    let mut live_press = Press::from_size([226.0, 100.0]);
    live_press.release_cutoff = Press::release_cutoff(226.0);
    live_press.press([18.0, 22.0], 1.0);
    live_press.drag([52.0, 27.0], 1.004);
    for (i, t) in frames.into_iter().enumerate() {
        grid.note_frame(t, t - 0.005, Some(0.00625), 8);
        live_press.follow(grid.clone());
        emit(&format!("live/{i}"), &press(live_press.state(t)));
    }
    live_press.end_press([18.0, 22.0], 1.42);
    emit("live/drop", &press(live_press.state(1.43)));

    for i in 0..32 {
        let layout = Layout::new(
            &[
                24.0 + 50.0 * random(),
                25.0 + 50.0 * random(),
                36.0 + 50.0 * random(),
            ],
            sizes[i % 3],
        );
        let p = layout.pill_frames[(i + 1) % 3].mid_x();
        let width = layout.control_size[0];
        let mut lens = Lens::new(layout, i % 3);
        if i % 2 == 0 {
            lens.set_frame_grid(Some(FrameGrid::new(0.0, 0.00625)));
        }
        lens.pointer_moved(p, 0.03);
        lens.mouse_down([p, 12.0], 0.1);
        for j in 0..16 {
            let t = 0.11 + f64::from(j) * 0.023;
            if i % 4 != 0 {
                lens.mouse_dragged(
                    [p + (random() - 0.5) * (width + 30.0), 7.0 + random() * 10.0],
                    t,
                );
            }
            emit(&format!("lens/{i}/{j}"), &lens_state(lens.state(t + 0.004)));
        }
        if i % 5 == 0 {
            lens.cancel(0.55);
        } else {
            lens.mouse_up([p, 0.0], 0.55);
        }
        if i % 5 == 1 {
            lens.set_selected((i + 2) % 3, true, 0.553, Some(2));
        }
        for (j, t) in [0.551, 0.6, 0.8, 1.1, 2.5].into_iter().enumerate() {
            emit(&format!("release/{i}/{j}"), &lens_state(lens.state(t)));
        }
    }
    let emit_f32 = |key: &str, values: &[f32]| {
        let values: Vec<_> = values
            .iter()
            .map(|value| format!("{:x}", value.to_bits()))
            .collect();
        println!("{key} {}", values.join(" "));
    };
    for (i, color) in [
        [0.5; 4],
        [1.0, 0.219608, 0.235294, 1.0],
        [0.25, 0.25034, 0.25, 0.0],
    ]
    .into_iter()
    .enumerate()
    {
        emit_f32(
            &format!("f32-tint/{i}"),
            &Tint::matrix_f32(color, true, false, true),
        );
    }
    for (i, inputs) in [[-2.5, 0.75, 0.16], [0.0, 1.0, 0.0], [1.0, -3.0, 1.0]]
        .into_iter()
        .enumerate()
    {
        emit_f32(
            &format!("f32-spring/{i}"),
            &Spring::FLEX_PRESS.evaluate_f32(inputs),
        );
    }
}
