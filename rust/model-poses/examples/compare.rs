use loom_model_payload::{Limits, decode};
use loom_model_poses::{Layer, Model, Player, Scratch, Vertex};
use std::fmt::Write;

#[derive(Default)]
struct Words(Vec<u32>);

impl Words {
    fn float(&mut self, v: f32) {
        self.0
            .push(if v.is_nan() { 0x7fc0_0000 } else { v.to_bits() });
    }
    fn floats<const N: usize>(&mut self, values: [f32; N]) {
        values.into_iter().for_each(|v| self.float(v));
    }
    fn vertices(&mut self, mesh: &loom_scene_3d::Submesh<'_>, shape: Option<&[Vertex]>) {
        for i in 0..mesh.positions.len() {
            let [u, v] = mesh.uv.get(i).copied().unwrap_or_default();
            self.floats(shape.map_or(mesh.positions[i], |s| s[i].position));
            self.float(u);
            self.floats(shape.map_or(mesh.normals[i], |s| s[i].normal));
            self.float(v);
            self.floats(mesh.weights.get(i).copied().unwrap_or([1., 0., 0., 0.]));
            for j in i * 4..i * 4 + 4 {
                self.0.push(
                    mesh.joints
                        .get(j)
                        .map_or(0, |v| u16::from_le_bytes(*v) as u32),
                );
            }
            self.0.push(mesh.cards.get(i).copied().unwrap_or_default());
            self.0.push(
                mesh.colors
                    .as_chunks()
                    .0
                    .get(i)
                    .map_or(0, |v| !u32::from_le_bytes(*v)),
            );
        }
    }
}

struct Report {
    text: String,
    full: bool,
}

impl Report {
    fn show(&mut self, label: &str, fill: impl FnOnce(&mut Words)) {
        let mut words = Words::default();
        fill(&mut words);
        self.text.push_str(label);
        if self.full {
            words
                .0
                .iter()
                .for_each(|w| write!(self.text, " {w:x}").unwrap());
            self.text.push('\n');
        } else {
            let hash = words.0.iter().fold(0xcbf2_9ce4_8422_2325_u64, |hash, &w| {
                (hash ^ u64::from(w)).wrapping_mul(0x100_0000_01b3)
            });
            writeln!(self.text, " {} {hash:x}", words.0.len()).unwrap();
        }
    }
}

fn number(text: &str) -> Option<f32> {
    u32::from_str_radix(text, 16).ok().map(f32::from_bits)
}

fn run(name: &str, payload: &[u8], steps: &str, report: &mut Report) {
    let Some(model) = decode(payload, Limits::STANDARD)
        .and_then(|model| Model::new(&model, loom_scene_3d::Trust::App))
        .ok()
    else {
        writeln!(report.text, "{name} refused").unwrap();
        return;
    };
    for (i, s) in model.asset().meshes.iter().enumerate() {
        report.show(&format!("{name} submesh{i}"), |w| {
            w.vertices(s, None);
            w.0.extend(&s.indices);
            w.floats(s.bounds.lo);
            w.floats(s.bounds.hi);
            w.0.extend([
                (s.indices.len() / 3) as u32,
                s.material as u32,
                (!s.joints.is_empty()).into(),
                (!s.cards.is_empty()).into(),
            ]);
        });
    }
    report.show(&format!("{name} bounds"), |w| {
        for bounds in [model.asset().bounds.unwrap(), model.bounds()] {
            w.floats(bounds.lo);
            w.floats(bounds.hi);
        }
    });
    report.show(&format!("{name} clips"), |w| {
        model
            .clips()
            .iter()
            .for_each(|clip| w.float(clip.duration()))
    });
    for i in 0..model.bind().len() {
        let joint = model.joint(&format!("j{i}")).unwrap();
        let part = model.asset().part(&format!("j{i}")).unwrap();
        report.show(&format!("{name} part{i}"), |w| {
            for (mesh, range) in part.pieces {
                w.0.extend([mesh, range.start, range.len()].map(|v| v as u32));
            }
            w.0.extend([joint as u32, part.triangles as u32]);
            w.floats(part.bounds.lo);
            w.floats(part.bounds.hi);
        });
    }
    let mut player = Player::new(&model);
    let mut scratch = Scratch::default();
    let mut skin = vec![[[0.0; 4]; 4]; model.bind().len()];
    player.evaluate(&model, &mut scratch, &mut skin);
    let mut shapes = vec![Vec::new(); model.asset().meshes.len()];
    for (at, line) in steps.lines().enumerate() {
        let f: Vec<&str> = line.split(' ').collect();
        let label = format!("{name} {at} {}", f[0]);
        match f[0] {
            "play" => {
                if let Some(clip) = model.clip(f[1]) {
                    player.play(
                        &model,
                        clip,
                        f[2] == "1",
                        number(f[3]).unwrap(),
                        number(f[4]),
                        number(f[5]),
                    );
                }
            }
            "stop" => player.stop(),
            "speed" => player.set_speed(number(f[1]).unwrap()),
            "time" => player.set_time(&model, number(f[1]).unwrap()),
            "walk" => player.set_locomotion(&model, f[1].parse().ok(), number(f[2]).unwrap()),
            "advance" => {
                player.advance(&model, number(f[1]).unwrap());
            }
            "layers" => {
                let layers: Vec<Layer> = f[1..]
                    .chunks(6)
                    .map(|f| Layer {
                        clip: model.clip(f[0]).unwrap_or(usize::MAX),
                        weight: number(f[1]).unwrap(),
                        joint: (f[2] != "-").then(|| model.joint(f[2]).unwrap_or(usize::MAX)),
                        sync: f[3] == "1",
                        looped: f[4] == "1",
                        additive: f[5] == "1",
                    })
                    .collect();
                player.set_layers(&model, &layers);
            }
            "pose" => {
                player.evaluate(&model, &mut scratch, &mut skin);
                report.show(&label, |w| {
                    for pose in scratch.local() {
                        w.floats(pose.translation);
                        w.floats(pose.rotation);
                        w.floats(pose.scale);
                    }
                    scratch
                        .global()
                        .iter()
                        .chain(&skin)
                        .flatten()
                        .for_each(|column| w.floats(*column));
                    for i in 0..model.asset().meshes.len() {
                        player.weights(&model, i).iter().for_each(|&v| w.float(v));
                    }
                });
            }
            "morph" => {
                if player.is_dirty() {
                    player.evaluate(&model, &mut scratch, &mut skin);
                }
                for (i, shape) in shapes.iter_mut().enumerate() {
                    let submesh = &model.asset().meshes[i];
                    let moved = model.morph(i).is_some_and(|morph| {
                        morph.apply(player.weights(&model, i), submesh, shape)
                    });
                    report.show(&format!("{label}{i}"), |w| {
                        if moved {
                            w.vertices(submesh, Some(shape));
                        }
                    });
                }
            }
            "bounds" => {
                let hidden: usize = f[1].parse().unwrap();
                let bounds = model.posed_bounds(&skin, |i| hidden >> i & 1 == 1);
                report.show(&label, |w| {
                    if let Some(bounds) = bounds {
                        w.floats(bounds.lo);
                        w.floats(bounds.hi);
                    }
                });
            }
            _ => panic!("{line}"),
        }
        report.show(&format!("{label} state"), |w| {
            w.0.push(player.clip().map_or(u32::MAX, |clip| clip as u32));
            w.floats([player.time(), player.speed()]);
            w.0.extend(
                [
                    player.is_looped(),
                    player.is_playing(),
                    player.is_blending(),
                    player.is_active(&model),
                ]
                .map(u32::from),
            );
        });
    }
}

fn main() {
    let arguments: Vec<String> = std::env::args().collect();
    let input = std::fs::read(&arguments[1]).unwrap();
    let only = arguments.get(2);
    let mut report = Report {
        text: String::new(),
        full: only.is_some(),
    };
    let mut rest = &input[..];
    let mut block = || {
        let (size, tail) = rest.split_first_chunk::<4>()?;
        let (block, tail) = tail.split_at(u32::from_le_bytes(*size) as usize);
        rest = tail;
        Some(block)
    };
    while let (Some(name), Some(payload), Some(steps)) = (block(), block(), block()) {
        let name = str::from_utf8(name).unwrap();
        if only.is_none_or(|only| only == name) {
            run(name, payload, str::from_utf8(steps).unwrap(), &mut report);
        }
    }
    std::fs::write(format!("{}.rust.txt", arguments[1]), report.text).unwrap();
}
