use motion::{Frame, FrameGrid, LensFlex, LensSprings, frame_center, soft, spring, tab};

fn emit(values: &[f64], flags: &[bool]) {
    let values = values.iter().map(|value| format!("{:x}", value.to_bits()));
    let flags = flags
        .iter()
        .map(|flag| if *flag { "1" } else { "0" }.to_owned());
    println!("{}", values.chain(flags).collect::<Vec<_>>().join(" "));
}

fn flex_cases() {
    for [width, height] in [
        [0.0, 0.0],
        [37.0, 70.0],
        [94.6667, 70.0],
        [512.0, 1.0],
        [1024.0, 2048.0],
    ] {
        let mut flex = LensFlex::default();
        for i in 0..240 {
            let time = f64::from(i) / 60.0 + if i > 80 { 0.1 } else { 0.0 };
            let center = if i < 120 {
                f64::from((i * i * 27) % 457)
            } else {
                300.0
            };
            let shown = flex.apply([-50.0f32, -50.0, 100.0, 100.0], time);
            emit(&shown, &[flex.is_settled(time)]);
            let [mid_x, _] = frame_center(shown);
            flex.follow(
                center + mid_x,
                111.67,
                [width, height],
                i < 160,
                time,
                1.0 / 60.0,
            );
        }
    }
}

fn rect(i: usize, draw: &mut impl FnMut(i32) -> i32) -> Frame {
    let x = f64::from(draw(3001) - 1500) / 8.0;
    let y = f64::from(draw(2001) - 1000) / 8.0;
    let w = f64::from(draw(1201)) / 8.0;
    let h = f64::from(draw(801)) / 8.0;
    [
        x,
        y,
        if i % 11 == 0 { -w } else { w },
        if i % 13 == 0 { -h } else { h },
    ]
}

fn main() {
    for value in [
        f64::NEG_INFINITY,
        -100.0,
        -0.0,
        0.0,
        0.75,
        1.1,
        1.15,
        1.2,
        100.0,
        f64::INFINITY,
        f64::NAN,
    ] {
        emit(&[soft(value, [0.75, 1.15])], &[]);
    }
    for center in [
        f64::NEG_INFINITY,
        -1.00001,
        -1.0,
        -0.0,
        1.0,
        1.00001,
        f64::INFINITY,
        f64::NAN,
    ] {
        for [from, to] in [[0.0, 1.0], [1.0, 0.0], [0.5, 0.75], [1.0, 1.0]] {
            let movement = spring(center, from, to);
            let tab = tab(from, to);
            let values: Vec<_> = [movement, tab.position, tab.size, tab.optics]
                .into_iter()
                .flat_map(|spring| [spring.response, spring.damping_fraction])
                .collect();
            emit(&values, &[]);
        }
    }
    flex_cases();

    let mut state = 11u64;
    let mut draw = |limit| {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        ((state >> 32) % limit as u64) as i32
    };
    for mode in 0..6 {
        for run in 0..48 {
            let mut lens = LensSprings::new(mode % 2 != 0);
            lens.place(rect(run, &mut draw), 0.0);
            let mut known = Vec::with_capacity(96);
            let mut times = Vec::with_capacity(96);
            for i in 0..96 {
                let time = i as f64 / 60.0;
                let goal = rect(i, &mut draw);
                if i % 3 == 0 || i % 7 == 0 {
                    lens.move_to(
                        goal,
                        f64::from(draw(5)) / 4.0,
                        time + f64::from(draw(3)) / 600.0,
                    );
                }
                if i % 29 == 13 {
                    lens.remove();
                }
                if i % 39 == 21 {
                    lens.place(goal, 0.5);
                }
                let grid = if mode >= 4 {
                    known.push(time);
                    times.push(time - 1.0 / 60.0);
                    let grid = FrameGrid {
                        known: &known,
                        link_times: &times,
                        live: true,
                        ..FrameGrid::new(0.0, 1.0 / 60.0)
                    };
                    lens.start_queued(false, || Some(grid), || Some(99.0));
                    Some(grid)
                } else {
                    if mode >= 2 {
                        lens.start_queued(false, || None, || (i % 5 != 0).then_some(time));
                    } else if run % 2 == 0 {
                        lens.start(time);
                    } else {
                        lens.start_queued(true, || None, || None);
                    }
                    None
                };
                let plain = lens.frame(time, grid);
                let flexed = lens.flexed_with_center(plain, time, grid, |frame| {
                    let [x, y] = frame_center(frame);
                    x - y / 8.0
                });
                let values: Vec<_> = plain
                    .into_iter()
                    .chain(flexed)
                    .chain([lens.progress(time, grid), lens.optics(time, grid)])
                    .collect();
                emit(&values, &[lens.is_settled(time), lens.is_placed()]);
            }
        }
    }
}
