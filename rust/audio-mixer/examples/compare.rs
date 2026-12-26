use loom_audio_mixer::resampler::Pace;
use loom_audio_mixer::{
    Bearing, Clip, Control, Graph, Inputs, Kind, Listener, Placement, Player, ReadHead, Renderer,
    Volumes, synth,
};
use std::collections::HashMap;
use std::error::Error;
use std::io::{self, BufRead, BufWriter, Write};
use std::str::{FromStr, SplitWhitespace};
use std::sync::Arc;

type Outcome<T> = Result<T, Box<dyn Error>>;

struct Fields<'a>(SplitWhitespace<'a>);

impl Fields<'_> {
    fn text(&mut self) -> Outcome<&str> {
        self.0.next().ok_or_else(|| "a field is missing".into())
    }

    fn number<T: FromStr<Err: Error + 'static>>(&mut self) -> Outcome<T> {
        Ok(self.text()?.parse()?)
    }

    fn flag(&mut self) -> Outcome<bool> {
        Ok(self.text()? == "1")
    }

    fn float(&mut self) -> Outcome<f32> {
        Ok(f32::from_bits(u32::from_str_radix(self.text()?, 16)?))
    }

    fn double(&mut self) -> Outcome<f64> {
        Ok(f64::from_bits(u64::from_str_radix(self.text()?, 16)?))
    }

    fn point(&mut self) -> Outcome<[f32; 3]> {
        Ok([self.float()?, self.float()?, self.float()?])
    }

    fn listener(&mut self) -> Outcome<Listener> {
        Ok(Listener {
            position: self.point()?,
            forward: self.point()?,
            up: self.point()?,
        })
    }

    fn samples(&mut self) -> Outcome<Vec<f32>> {
        let mut samples = Vec::new();
        for word in self.text()?.as_bytes().as_chunks::<8>().0 {
            let bits = u32::from_str_radix(str::from_utf8(word)?, 16)?;
            samples.push(f32::from_bits(bits.swap_bytes()));
        }
        Ok(samples)
    }
}

struct Session {
    control: Control,
    renderer: Renderer,
    clips: HashMap<usize, Arc<Clip>>,
    graphs: HashMap<usize, Graph>,
    players: HashMap<usize, Player>,
    output: Vec<f32>,
}

impl Session {
    fn new() -> Self {
        let (control, renderer) = Control::new();
        Self {
            control,
            renderer,
            clips: HashMap::new(),
            graphs: HashMap::new(),
            players: HashMap::new(),
            output: Vec::new(),
        }
    }

    fn graph(&self, fields: &mut Fields) -> Outcome<Graph> {
        Ok(*self.graphs.get(&fields.number()?).ok_or("graph")?)
    }

    fn player(&self, fields: &mut Fields) -> Outcome<Player> {
        Ok(*self.players.get(&fields.number()?).ok_or("player")?)
    }

    fn run(&mut self, line: &str, output: &mut impl Write) -> Outcome<()> {
        let fields = &mut Fields(line.split_whitespace());
        let command = fields.text()?.to_owned();
        match command.as_str() {
            "new" => *self = Self::new(),
            "clip" => {
                let (id, channels, rate) = (fields.number()?, fields.number()?, fields.number()?);
                let clip = Clip::new(fields.samples()?, channels, rate).map_err(|_| "clip")?;
                self.clips.insert(id, Arc::new(clip));
            }
            "graph" => {
                let id = fields.number()?;
                self.graphs.insert(id, self.control.add_graph());
            }
            "attach" => self.control.attach(self.graph(fields)?),
            "detach" => self.control.detach(self.graph(fields)?),
            "volumes" => {
                let graph = self.graph(fields)?;
                let volumes = Volumes {
                    master: fields.float()?,
                    effects: fields.float()?,
                    music: fields.float()?,
                };
                self.control.set_volumes(graph, volumes);
            }
            "distance" => {
                let graph = self.graph(fields)?;
                let (maximum, rolloff) = (fields.float()?, fields.float()?);
                self.control.set_distance(graph, maximum, rolloff);
            }
            "listener" => {
                let graph = self.graph(fields)?;
                self.control.set_listener(graph, fields.listener()?);
            }
            "player" => {
                let (id, graph) = (fields.number()?, self.graph(fields)?);
                let kind = match fields.text()? {
                    "stereo" => Kind::Stereo,
                    "spatial" => Kind::Spatial,
                    _ => Kind::Music,
                };
                let player = self.control.add_player(graph, kind).ok_or("graph")?;
                self.players.insert(id, player);
            }
            "load" => {
                let player = self.player(fields)?;
                let clip = self.clips.get(&fields.number()?).ok_or("clip")?;
                let (loops, offset) = (fields.flag()?, fields.double()?);
                self.control.load(player, clip, loops, offset);
            }
            "play" => self.control.play(self.player(fields)?),
            "pause" => self.control.pause(self.player(fields)?),
            "stop" => self.control.stop(self.player(fields)?),
            "volume" => {
                let player = self.player(fields)?;
                self.control.set_volume(player, fields.float()?);
            }
            "pan" => {
                let player = self.player(fields)?;
                self.control.set_pan(player, fields.float()?);
            }
            "rate" => {
                let player = self.player(fields)?;
                self.control.set_rate(player, fields.float()?);
            }
            "position" => {
                let player = self.player(fields)?;
                self.control.set_position(player, fields.point()?);
            }
            "binaural" => {
                let player = self.player(fields)?;
                self.control.set_binaural(player, fields.flag()?);
            }
            "interrupt" => self.control.interrupt(),
            "halt" => {
                self.renderer.settle();
                self.control.interrupt();
            }
            "render" => {
                self.output.resize(fields.number::<usize>()? * 2, 0.0);
                self.renderer.render(&mut self.output);
                write(output, self.output.iter().copied())?;
            }
            _ => compute(&command, fields, output)?,
        }
        Ok(())
    }
}

fn compute(command: &str, fields: &mut Fields, output: &mut impl Write) -> Outcome<()> {
    match command {
        "synth" => {
            let clip = synth::make(fields.text()?).ok_or("synth")?;
            let channels = (0..clip.channels()).flat_map(|index| clip.channel(index));
            write(output, channels.copied())?;
        }
        "filter" => {
            let pace = Pace::new(fields.double()?, fields.float()?);
            let filter = pace.filter();
            let shape = [filter.number() as f32, filter.half() as f32];
            write(output, shape.into_iter().chain(filter.weights()))?;
        }
        "bearing" => {
            let bearing = Bearing::new(fields.point()?, &fields.listener()?);
            let ears = [bearing.left, bearing.right].map(|ear| [ear.delay, ear.shade]);
            let rest = [bearing.rear, bearing.distance];
            write(output, ears.into_iter().flatten().chain(rest))?;
        }
        "placement" => {
            let pan = fields.float()?;
            let offset = if fields.flag()? {
                Some(fields.point()?)
            } else {
                None
            };
            let placement = Placement::new(pan, offset, fields.float()?, fields.float()?);
            let point = placement.point(&fields.listener()?);
            let heard = [placement.pan, placement.attenuation];
            write(output, heard.into_iter().chain(point))?;
        }
        "head" => {
            let (frames, rate) = (fields.number()?, fields.number()?);
            let mut head = ReadHead::new(frames, rate, fields.flag()?, fields.double()?);
            let mut seen = vec![head.cursor() as f32];
            while let Ok(step) = fields.text().map(str::to_owned) {
                let count = fields.number()?;
                match step.as_str() {
                    "take" => {
                        let part = head.take(count).unwrap_or_default();
                        seen.extend([part.start as f32, part.end as f32]);
                    }
                    "pass" => head.pass(count),
                    _ => head.back(count),
                }
                seen.push(head.cursor() as f32);
            }
            write(output, seen)?;
        }
        "inputs" => {
            let mut inputs = Inputs::new(fields.number()?);
            let mut seen = Vec::new();
            while let Ok(step) = fields.text().map(str::to_owned) {
                seen.push(f32::from(inputs.is_full()));
                if step == "take" {
                    seen.push(inputs.take_highest() as f32);
                } else {
                    inputs.give_back(fields.number()?);
                }
            }
            write(output, seen)?;
        }
        _ => return Err(format!("unknown command {command}").into()),
    }
    Ok(())
}

fn write(output: &mut impl Write, samples: impl IntoIterator<Item = f32>) -> io::Result<()> {
    let bytes: Vec<u8> = samples
        .into_iter()
        .map(|sample| if sample.is_nan() { f32::NAN } else { sample })
        .flat_map(f32::to_le_bytes)
        .collect();
    output.write_all(&(bytes.len() as u32).to_le_bytes())?;
    output.write_all(&bytes)
}

fn main() -> Outcome<()> {
    let mut output = BufWriter::new(io::stdout().lock());
    let mut session = Session::new();
    for line in io::stdin().lock().lines() {
        session.run(&line?, &mut output)?;
    }
    Ok(())
}
