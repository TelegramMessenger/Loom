use loom_glass::disc_placement::{Ease, Placement, Term, Weighted};
use loom_glass::lens::SegmentedLens;
use loom_glass::sdf::{self, Step};
use loom_glass::segments::{SegmentSize, SegmentedLayout};
use loom_glass::spring::{Spring, SpringValue};
use loom_glass::{Element, PyramidPlan, Recipe, Style, pack, pack_tint};
use loom_glass::{Point, Rect, Size};
use std::hint::black_box;
use std::time::Instant;

fn peak_kb() -> u64 {
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|text| {
            text.lines()
                .find(|line| line.starts_with("VmHWM"))
                .and_then(|line| line.split_whitespace().nth(1).and_then(|n| n.parse().ok()))
        })
        .unwrap_or(0)
}

fn bench(name: &str, runs: usize, mut body: impl FnMut(usize) -> f64) {
    let mut sink = 0.0;
    for k in 0..3 {
        sink += body(k);
    }
    let mut times = Vec::with_capacity(runs);
    for k in 0..runs {
        let start = Instant::now();
        sink += body(k);
        times.push(start.elapsed().as_nanos() as f64 / 1000.0);
    }
    times.sort_by(f64::total_cmp);
    black_box(sink);
    println!(
        "{name}\tn={runs}\tmedian_us={:.2}\tp99_us={:.2}\tworst_us={:.2}\tpeak_rss_kb={}",
        times[runs / 2],
        times[runs * 99 / 100],
        times[runs - 1],
        peak_kb()
    );
}

struct Random(u64);

impl Random {
    fn next(&mut self) -> f64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 11) as f64 / (1u64 << 53) as f64
    }
}

fn panel(count: usize, k: usize) -> f64 {
    let recipe = Recipe {
        dark: k % 2 < 1,
        style: if k % 5 < 1 {
            Style::Clear
        } else {
            Style::Regular
        },
        interacting: k % 3 < 1,
        ..Recipe::default()
    };
    let frames: Vec<(Rect, f64)> = (0..count)
        .map(|e| {
            (
                Rect::new(
                    20.0 + e as f64 * 30.0,
                    40.0 + (k % 7) as f64,
                    180.0 + e as f64,
                    56.0 + (k % 11) as f64,
                ),
                28.0,
            )
        })
        .collect();
    let scene = recipe.scene("recipe", Size::new(1200.0, 800.0), 2.0, &frames, 1.0);
    let plan = PyramidPlan::new(&scene);
    let uniforms = pack(&scene, &plan.geometry());
    let mut tint = pack_tint(&Recipe::system_blue_tint(recipe.dark, 1.0), 2.2, false);
    tint[0] += 1.0;
    f64::from(uniforms[40]) + f64::from(tint[0]) + plan.mips as f64
}

fn panel_reusing(
    count: usize,
    k: usize,
    frames: &mut Vec<(Rect, f64)>,
    elements: &mut Vec<Element>,
) -> f64 {
    let recipe = Recipe {
        dark: k % 2 < 1,
        style: if k % 5 < 1 {
            Style::Clear
        } else {
            Style::Regular
        },
        interacting: k % 3 < 1,
        ..Recipe::default()
    };
    frames.clear();
    frames.extend((0..count).map(|e| {
        (
            Rect::new(
                20.0 + e as f64 * 30.0,
                40.0 + (k % 7) as f64,
                180.0 + e as f64,
                56.0 + (k % 11) as f64,
            ),
            28.0,
        )
    }));
    let scene = recipe.scene_with(
        "recipe",
        Size::new(1200.0, 800.0),
        2.0,
        frames,
        1.0,
        std::mem::take(elements),
    );
    let plan = PyramidPlan::new(&scene);
    let uniforms = pack(&scene, &plan.geometry());
    let mut tint = pack_tint(&Recipe::system_blue_tint(recipe.dark, 1.0), 2.2, false);
    tint[0] += 1.0;
    let sum = f64::from(uniforms[40]) + f64::from(tint[0]) + plan.mips as f64;
    *elements = scene.elements;
    sum
}

fn star(n: usize, k: usize) -> Vec<Step> {
    let mut random = Random(k as u64 + 1);
    let mut steps = vec![Step::Move(Point::new(100.0, 0.0))];
    for i in 1..=n {
        let a = i as f64 / n as f64 * 2.0 * std::f64::consts::PI;
        let radius = 100.0 + 60.0 * random.next();
        let b = a - 0.5 / n as f64 * 2.0 * std::f64::consts::PI;
        steps.push(Step::Cubic(
            Point::new(radius * b.cos() * 1.2, radius * b.sin() * 1.2),
            Point::new(radius * a.cos() * 0.8, radius * a.sin() * 0.8),
            Point::new(radius * a.cos(), radius * a.sin()),
        ));
    }
    steps.push(Step::Close);
    steps
}

fn main() {
    let mode = std::env::args().nth(1).unwrap_or_else(|| "all".into());
    let all = mode == "all";
    if mode == "panel" || all {
        bench("panel-1-element (recipe+plan+pack)", 20000, |k| panel(1, k));
        bench("panel-16-elements (recipe+plan+pack)", 5000, |k| {
            panel(16, k)
        });
        let (mut frames, mut elements) = (Vec::new(), Vec::new());
        bench("panel-1-element, caller's buffers reused", 20000, |k| {
            panel_reusing(1, k, &mut frames, &mut elements)
        });
        bench("panel-16-elements, caller's buffers reused", 5000, |k| {
            panel_reusing(16, k, &mut frames, &mut elements)
        });
    }
    if mode == "sdf" || all {
        let big: Vec<Vec<Step>> = (0..8).map(|k| star(300, k)).collect();
        bench("outline: 300 cubics -> segments (2048 limit)", 2000, |k| {
            sdf::segments(&big[k % 8], 0.02, sdf::SEGMENT_LIMIT).map_or(0, |s| s.len()) as f64
        });
        bench(
            "outline: 300 cubics -> fillable (analysis, crossings)",
            300,
            |k| f64::from(u8::from(sdf::fillable(&big[k % 8], 2.0))),
        );
        let segments: Vec<Vec<f32>> = big
            .iter()
            .map(|steps| {
                sdf::segments(steps, 0.5 / 2.0, sdf::ANALYSIS_SEGMENT_LIMIT).expect("segments")
            })
            .collect();
        bench(
            &format!(
                "outline: intersections of {} segments",
                segments[0].len() / 4
            ),
            300,
            |k| sdf::intersections(&segments[k % 8], 1000).map_or(-1.0, |n| n as f64),
        );
        let mut random = Random(9);
        let floats: Vec<f32> = (0..4096)
            .map(|_| (random.next() * 20.0 - 10.0) as f32)
            .collect();
        bench("halves of 4096 floats", 3000, |_| {
            sdf::halves(&floats).len() as f64
        });
    }
    if mode == "spring" || all {
        let springs: Vec<SpringValue> = (0..64)
            .map(|k| {
                let mut s = SpringValue::new(
                    0.0,
                    if k % 2 < 1 {
                        Spring::LIFT
                    } else {
                        Spring::FLEX_PRESS
                    },
                );
                s.retarget(
                    10.0 + k as f64,
                    if k % 3 < 1 {
                        Spring::MOVE
                    } else {
                        Spring::FLEX_PRESS
                    },
                    0.0,
                    0.0,
                );
                s
            })
            .collect();
        bench("64 springs: value+velocity at t (one frame)", 20000, |k| {
            let t = (k % 60) as f64 / 60.0;
            springs.iter().map(|s| s.value(t) + s.velocity(t)).sum()
        });
        bench("settleTime of one spring (eps 1e-3)", 3000, |k| {
            Spring::FLEX_PRESS.settle_time(5.0 + (k % 9) as f64, 0.1, 1e-3)
        });
    }
    if mode == "lens" || all {
        let layout = SegmentedLayout::new(
            &[48.0, 44.0, 66.0, 62.0],
            SegmentSize::from_name("large").expect("size"),
        );
        bench(
            "segmented lens: press, drag, release, 40 frames of state(at:)",
            3000,
            |k| {
                let mut lens = SegmentedLens::new(layout.clone(), 0);
                lens.mouse_down(30.0, 10.0, 0.0);
                lens.mouse_dragged(120.0 + (k % 40) as f64, 10.0, 0.1);
                lens.mouse_up(150.0, 10.0, 0.2);
                let mut sum = 0.0;
                for f in 0..40 {
                    let s = lens.state(0.2 + f as f64 / 120.0);
                    sum += s.rect.x + s.p + s.platter.scale;
                }
                sum
            },
        );
        let mut lens = SegmentedLens::new(layout, 0);
        lens.mouse_down(30.0, 10.0, 0.0);
        lens.mouse_dragged(140.0, 10.0, 0.1);
        lens.mouse_up(150.0, 10.0, 0.2);
        bench(
            "segmented lens: one frame state(at:) while moving",
            100000,
            |k| {
                let s = lens.state(0.2 + (k % 30) as f64 / 120.0);
                s.rect.x + s.p + s.platter.scale
            },
        );
    }
    if mode == "disc" || all {
        let mut random = Random(5);
        let (mut xs, mut ys) = (Vec::new(), Vec::new());
        let mut y = 8.0;
        while y <= 792.0 {
            let mut x = 8.0;
            while x <= 1192.0 {
                xs.push(x);
                ys.push(y);
                x += 20.0;
            }
            y += 20.0;
        }
        let mut rects = Vec::new();
        let mut discs = Vec::new();
        for _ in 0..40 {
            rects.extend([
                random.next() * 1100.0,
                random.next() * 700.0,
                40.0 + random.next() * 120.0,
                30.0 + random.next() * 80.0,
            ]);
        }
        for _ in 0..60 {
            discs.extend([
                random.next() * 1200.0,
                random.next() * 800.0,
                8.0 + random.next() * 30.0,
            ]);
        }
        let placement = Placement::new(1200.0, 800.0, &xs, &ys, &rects, &discs);
        let terms = [
            Weighted {
                term: Term::Size,
                weight: 1.0,
                times: 1.0,
            },
            Weighted {
                term: Term::Room(40.0),
                weight: 0.5,
                times: 1.0,
            },
            Weighted {
                term: Term::Gap {
                    spacing: 1.2,
                    overlap: 4.0,
                    cap: 60.0,
                },
                weight: 0.8,
                times: 1.0,
            },
            Weighted {
                term: Term::Distance(600.0, 400.0),
                weight: -0.01,
                times: 1.0,
            },
            Weighted {
                term: Term::Balance(600.0, 400.0),
                weight: -0.02,
                times: 1.0,
            },
            Weighted {
                term: Term::Align(10.0),
                weight: 0.3,
                times: 1.0,
            },
            Weighted {
                term: Term::Noise(7),
                weight: 0.1,
                times: 1.0,
            },
        ];
        println!(
            "cells={} rects={} discs={}",
            xs.len(),
            rects.len() / 4,
            discs.len() / 3
        );
        bench("disc placement: best (all terms)", 30, |k| {
            let best = placement.best(
                60.0 + (k % 5) as f64,
                6.0,
                [1.0, 1.1, 1.0],
                Ease {
                    base: 0.6,
                    more: 0.4,
                    range: 30.0,
                },
                &terms,
            );
            best.map_or(0.0, |b| b.0 + b.2)
        });
        bench("disc placement: nearest", 300, |k| {
            placement
                .nearest(100.0 + (k % 500) as f64, 300.0, None, 8.0, 12.0)
                .map_or(0.0, |p| p.0)
        });
    }
}
