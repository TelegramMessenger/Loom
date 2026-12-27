#![forbid(unsafe_code)]
use loom_scene_3d::*;
use std::io::{self, BufRead};
use std::time::Instant;
const MESH: Bounds = Bounds {
    lo: [-0.5, -1., -2.],
    hi: [1., 2., 3.],
};
fn id(i: usize) -> Id {
    Id {
        index: i as u32,
        generation: 1,
    }
}
fn bench(n: usize) {
    let mut scene = Scene::new(Trust::App);
    let mut cmds = Vec::new();
    for i in 0..10000 {
        cmds.push(Command::Add(
            None,
            Node {
                pose: Pose {
                    position: [i as f32, 1., 2.],
                    ..Default::default()
                },
                shape: Some(MESH),
                ..Default::default()
            },
        ));
        if i < n {
            cmds.push(Command::Move(
                id(i),
                Some(Motion {
                    velocity: [1., 2., 3.],
                    spin: [3., 7., 11.],
                    ..Default::default()
                }),
            ))
        }
    }
    scene.frame(0., 0., &cmds, &mut NoPhysics);
    drop(cmds);
    let mut sum = 0u64;
    for f in 1..=360 {
        let start = Instant::now();
        let snap = scene.frame(f as f64 / 60., 1. / 60., &[], &mut NoPhysics);
        let ns = start.elapsed().as_nanos();
        if let Some(b) = snap.get(id(f % n)).and_then(|p| p.bounds) {
            sum += u64::from(b.hi[0].to_bits())
        }
        println!("{ns}");
    }
    println!("{sum}");
}
fn page(path: &str) -> Result<(), String> {
    use loom_runtime::{
        binary::DecodeProfile,
        document::decode,
        model::SlotId,
        session::{Event, Input, Session},
    };
    let bytes = std::fs::read(path).map_err(|e| e.to_string())?;
    let doc = decode(&bytes, DecodeProfile::Bundled).map_err(|e| format!("{e:?}"))?;
    let mut session =
        Session::open(doc, loom_runtime::model::Trust::App).map_err(|e| format!("{e:?}"))?;
    let mut scene = DocumentScene::new(Trust::App);
    let mut renderer = loom_raster_3d::Renderer::default();
    for step in 0..5 {
        let events = match step {
            1 => vec![Event::Set(SlotId(0), Input::Int(5))],
            3 | 4 => vec![Event::Set(SlotId(1), Input::Bool(step == 4))],
            _ => vec![],
        };
        if !events.is_empty() {
            session.step(&events).map_err(|e| format!("{e:?}"))?;
        }
        let root = session
            .instances()
            .iter()
            .position(|n| n.kind == 24)
            .ok_or("missing scene")?;
        let f = scene
            .frame_session(&session, 1, root, 0., [64.; 2], &mut NoPhysics, &mut Rest)
            .map_err(|e| format!("{e:?}"))?;
        dump(
            f.picture
                .view
                .view_proj
                .into_iter()
                .flatten()
                .map(f32::to_bits),
        );
        for instance in session.instances() {
            if let Some(p) = f
                .snapshot
                .authored(instance.identity.0)
                .and_then(|id| f.snapshot.get(id))
            {
                dump(
                    p.world
                        .into_iter()
                        .chain(p.instance)
                        .flatten()
                        .map(f32::to_bits),
                );
                if let Some(b) = p.bounds {
                    dump(b.lo.into_iter().chain(b.hi).map(f32::to_bits));
                }
            }
        }
        let image = renderer
            .draw(f.picture, 64, 64)
            .map_err(|e| format!("{e:?}"))?;
        dump(image.pixels.iter().copied().map(u32::from));
    }
    Ok(())
}
fn main() {
    if std::env::args().nth(1).as_deref() == Some("page") {
        if let Err(e) = page(&std::env::args().nth(2).unwrap_or_default()) {
            eprintln!("{e}");
            std::process::exit(1);
        }
        return;
    }
    if std::env::args().nth(1).as_deref() == Some("model") {
        return model(100000, true);
    }
    if let Some(n) = std::env::args()
        .nth(1)
        .and_then(|s| s.parse::<usize>().ok())
        .filter(|n| (1..=10000).contains(n))
    {
        return bench(n);
    }
    let mut lines = io::stdin().lock().lines().map_while(Result::ok);
    while let Some(header) = lines.next() {
        if !header.starts_with("tree ") {
            more(&header);
            continue;
        }
        let Some(count) = header
            .strip_prefix("tree ")
            .and_then(|s| s.parse::<usize>().ok())
            .filter(|&n| n <= 20000)
        else {
            break;
        };
        let mut scene = Scene::new(Trust::App);
        let mut cmds = Vec::new();
        for i in 0..count {
            let Some(line) = lines.next() else { return };
            let w: Vec<i64> = line
                .split_whitespace()
                .filter_map(|s| s.parse().ok())
                .collect();
            if w.len() != 22 {
                return;
            }
            let v = |j: usize, f: f32| {
                std::array::from_fn(|k| scalar(f32::from_bits(w[j + k] as u32) as f64, f))
            };
            cmds.push(Command::Add(
                (w[0] >= 0).then(|| id(w[0] as usize)),
                Node {
                    pose: Pose {
                        position: v(4, 0.),
                        rotation: v(7, 0.),
                        scale: v(10, 1.),
                    },
                    size: v(13, 1.),
                    shape: (w[1] == 0).then_some(MESH),
                    visible: w[2] == 1,
                },
            ));
            if w[3] == 1 {
                cmds.push(Command::Move(
                    id(i),
                    Some(Motion {
                        velocity: v(16, 0.),
                        spin: v(19, 0.),
                        wrap: [-4., 5.],
                    }),
                ))
            }
        }
        for f in 0..4 {
            if f == 2 && count > 0 {
                cmds.push(Command::Show(id(0), false))
            }
            let snap = scene.frame(f as f64 / 60., 1. / 60., &cmds, &mut NoPhysics);
            cmds.clear();
            println!("{count} {f} {}", snap.moving as u8);
            for i in 0..count {
                let Some(p) = snap.get(id(i)) else { return };
                let mut row = format!("{count} {f} {i} {}", p.shown as u8);
                for x in p.world.into_iter().chain(p.instance).flatten().chain(
                    p.bounds
                        .into_iter()
                        .flat_map(|b| b.lo.into_iter().chain(b.hi)),
                ) {
                    use std::fmt::Write;
                    let _ = write!(row, " {}", x.to_bits());
                }
                println!("{row}")
            }
        }
    }
}
fn dump(w: impl IntoIterator<Item = u32>) {
    println!(
        "{}",
        w.into_iter()
            .map(|x| x.to_string())
            .collect::<Vec<_>>()
            .join(" ")
    )
}
fn model(count: usize, bench: bool) {
    let mut positions = Vec::new();
    for i in 0..count {
        let (x, y, z) = ((i % 317) as f32, (i / 317) as f32, (i % 19) as f32);
        positions.extend([[x, y, z], [x + 1., y, z + 2.], [x, y + 2., z - 1.]])
    }
    let indices: Vec<_> = (0..count as u32 * 3).collect();
    let mut total = 0u64;
    for k in 0..if bench { 20 } else { 1 } {
        let start = Instant::now();
        let Ok(m) = Submesh::new(positions.clone(), vec![], indices.clone(), Trust::App) else {
            return;
        };
        if bench {
            println!("{}", start.elapsed().as_nanos());
            total += m.normals[k][0].to_bits() as u64 + m.bounds.hi[0].to_bits() as u64;
        } else {
            dump(
                [m.bounds.lo, m.bounds.hi]
                    .into_iter()
                    .flatten()
                    .map(f32::to_bits),
            );
            for (p, n) in m.positions.into_iter().zip(m.normals) {
                dump([p, n].into_iter().flatten().map(f32::to_bits))
            }
        }
    }
    if bench {
        println!("{total}")
    }
}
fn more(header: &str) {
    let a: Vec<i64> = header
        .split_whitespace()
        .filter_map(|s| s.parse().ok())
        .collect();
    let f = |i: usize| f32::from_bits(a[i] as u32);
    let v = |i: usize| [f(i), f(i + 1), f(i + 2)];
    match a.first() {
        Some(1) if a.len() == 15 => {
            let c = Camera {
                ortho_size: (a[1] == 1).then(|| f(2)),
                shift: [f(3), f(4)],
                fov: f(7),
                ..Default::default()
            };
            let m = c.lens(f(5), f(6));
            let ps = planes(m);
            dump(m.into_iter().chain(ps).flatten().map(f32::to_bits));
            println!(
                "{}",
                Bounds {
                    lo: v(8),
                    hi: v(11)
                }
                .visible(&ps, f(14)) as u8
            );
            let p = Panel {
                size: [400., 200.],
                width: f(2),
                frame: [10., 20., 100., 50.],
                view: m,
                world: IDENTITY,
                centre: [0.; 3],
                eye: [0.; 3],
                shown: true,
                depth: 0,
                mode: 0,
            }
            .place(|_, _| false);
            dump(p.matrix.into_iter().flatten().map(f32::to_bits))
        }
        Some(2) if a.len() >= 6 => {
            let palette: Vec<_> = (0..64u32).map(|i| i.wrapping_mul(0x9e3779b1)).collect();
            let cells: Vec<_> = a[6..].iter().map(|&v| v as u8).collect();
            let m = voxel_mesh(
                [a[1], a[2], a[3]].map(|x| x as usize),
                &cells,
                &palette,
                f(4),
                a[5] != 0,
            );
            dump([m.lo, m.hi].into_iter().flatten().map(f32::to_bits));
            for v in m.vertices {
                dump(
                    v.position
                        .into_iter()
                        .map(f32::to_bits)
                        .chain([v.normal, v.color]),
                )
            }
            dump(m.indices)
        }
        Some(3) if a.len() == 5 => {
            let mut e = Emitter::new(&EmitterSpec {
                rate: f(1),
                life: [f(2); 2],
                seed: a[3].clamp(-1000000, 1000000) as u32,
                spread: f(4),
                ..Default::default()
            });
            e.advance(0.25, IDENTITY, 100);
            let mut instances = Vec::new();
            e.instances_into(&mut instances);
            println!("{}", instances.len());
            for i in instances {
                dump(
                    [i.place, i.motion, i.color, i.extra]
                        .into_iter()
                        .flatten()
                        .map(f32::to_bits),
                )
            }
        }
        Some(5) if a.len() == 23 => {
            let m = std::array::from_fn(|i| std::array::from_fn(|j| f(1 + i * 4 + j)));
            let panel = PanelProjection::new(m, std::array::from_fn(|i| f(17 + i) as f64));
            let p = [f(21) as f64, f(22) as f64];
            let mut result = vec![panel.depth(p)];
            if let Some(([x, y], w)) = panel.project(p) {
                result.extend([x, y, w])
            }
            if let Some(q) = panel.unproject(p) {
                result.extend(q)
            }
            if let Some(t) = panel.tangent(p) {
                result.extend(t)
            }
            println!(
                "{}",
                result
                    .into_iter()
                    .map(|x| x.to_bits().to_string())
                    .collect::<Vec<_>>()
                    .join(" ")
            );
        }
        Some(6) if a.len() >= 3 => {
            let mut b = TickBudget::new(
                match a[1] {
                    0 => Trust::Untrusted,
                    1 => Trust::User,
                    _ => Trust::App,
                },
                f(2) as f64,
            );
            for j in 3..a.len() {
                let froze = b.record(f(j) as f64);
                println!(
                    "{} {} {} {} {} {} {}",
                    b.budget_ms.to_bits(),
                    b.last_ms.to_bits(),
                    b.max_ms.to_bits(),
                    b.ticks,
                    b.overruns,
                    b.frozen as u8,
                    froze as u8
                )
            }
        }
        Some(7) if a.len() == 33 => {
            let heights: Vec<_> = a[8..].iter().map(|&v| v as f32).collect();
            let params = loom_terrain_particles::terrain::GridParams {
                width: 4,
                depth: 4,
                cell: 1.,
                step: 0.5,
                blocks: a[1] == 1,
                stops: &[],
                steep: None,
            };
            if let Some((t, n)) = Terrain::new(params, &heights)
                .ok()
                .and_then(|grid| grid.ray(v(2), v(5)))
            {
                dump([t, n[0], n[1], n[2]].map(f32::to_bits))
            } else {
                println!("-")
            }
        }
        Some(8) if a.len() >= 17 => {
            let pixels = a[17..].iter().map(|&i| i as u8).collect();
            let Some(texture) = sprite(a[1] as usize, a[2] as usize, pixels) else {
                println!("-");
                return;
            };
            let extra = std::array::from_fn(|i| f(3 + i));
            let dx = [f(13), f(14)];
            let dy = [f(15), f(16)];
            let level = paint_sprite(&texture, [0., extra[1], extra[2], 0.], [1.; 4], false)
                .map_or(0, |b| b.level(dx, dy));
            println!("{level}");
            let color = std::array::from_fn(|i| f(7 + i));
            let c = paint_sprite(&texture, extra, color, false)
                .map_or([0.; 4], |b| b.sample([f(11), f(12)], level));
            dump(c.map(f32::to_bits))
        }
        Some(9) if (a.len() - 1) % 10 == 0 => {
            let mut phase = Phases::default();
            for j in (1..a.len()).step_by(10) {
                phase.advance(
                    f(j) as f64,
                    v(j + 1),
                    f(j + 4),
                    (a[j + 5] != 0).then(|| [f(j + 6), f(j + 7)]),
                );
                println!(
                    "{} {}",
                    [
                        phase.gust,
                        phase.wind,
                        phase.turns,
                        phase.sway,
                        phase.clouds[0],
                        phase.clouds[1]
                    ]
                    .into_iter()
                    .map(|x| x.to_bits().to_string())
                    .collect::<Vec<_>>()
                    .join(" "),
                    phase.moving as u8
                );
                dump(
                    phase
                        .direction
                        .into_iter()
                        .chain([phase.wave([f(j + 8), 0., f(j + 9)], f(j))])
                        .map(f32::to_bits),
                )
            }
        }
        Some(10) if a.len() >= 3 && (0..=100000).contains(&a[1]) => {
            let n = a[1] as usize;
            let end = 3 + n * 3;
            let faces = end + if a[2] == 1 { n * 3 } else { 0 };
            if faces > a.len() {
                return;
            }
            let vectors = |span: std::ops::Range<usize>| span.step_by(3).map(v).collect();
            let Ok(sub) = Submesh::new(
                vectors(3..end),
                vectors(end..faces),
                a[faces..].iter().map(|i| *i as u32).collect(),
                Trust::App,
            ) else {
                println!("-");
                return;
            };
            dump(
                [sub.bounds.lo, sub.bounds.hi]
                    .into_iter()
                    .flatten()
                    .map(f32::to_bits),
            );
            for n in sub.normals {
                dump(n.map(f32::to_bits));
            }
        }
        Some(11) if a.len() >= 2 && (a.len() - 2) % 12 == 0 => {
            let lamps = (2..a.len())
                .step_by(12)
                .filter(|&j| a[j + 2] != 0)
                .map(|j| {
                    let kind = match a[j] {
                        0 => LightKind::Sun {
                            direction: v(j + 6),
                            shadows: a[j + 3] != 0,
                        },
                        1 => LightKind::Ambient,
                        _ => LightKind::Point { range: f(j + 5) },
                    };
                    (
                        Lamp {
                            kind,
                            color: a[j + 1] as u32,
                            intensity: f(j + 4),
                        },
                        v(j + 9),
                    )
                });
            let mut light = loom_raster_3d::Light::default();
            let active = illuminate(&mut light, lamps, a[1] != 0);
            dump(
                [light.towards_sun, light.sun, light.ambient]
                    .into_iter()
                    .flatten()
                    .map(f32::to_bits),
            );
            println!("{} {}", active as u8, light.points.len());
            for p in light.points {
                dump(
                    p.position
                        .into_iter()
                        .chain([p.range])
                        .chain(p.color)
                        .chain([0.])
                        .map(f32::to_bits),
                );
            }
        }
        Some(4) if a.len() == 2 && (0..=100000).contains(&a[1]) => model(a[1] as usize, false),
        _ => (),
    }
}
