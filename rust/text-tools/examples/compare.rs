use loom_text_tools::{
    Kind, Pairs, Template, Window, clusters, each_run, has_complete_tail, is_space_unit, links, marks, needs_parsing,
    pairs, pairs_in, parse, window,
};
use std::error::Error;
use std::hint::black_box;
use std::io::{self, BufRead, BufWriter, Write};
use std::ops::Range;
use std::time::Instant;

fn digits(hex: &str, width: usize) -> impl Iterator<Item = u16> {
    hex.as_bytes().chunks_exact(width).map(|digits| {
        digits.iter().fold(0, |value, &digit| value << 4 | u16::from(digit - if digit < 58 { 48 } else { 87 }))
    })
}

fn units(hex: &str) -> Vec<u16> {
    digits(hex, 4).collect()
}

fn string(hex: &str) -> Result<String, Box<dyn Error>> {
    Ok(String::from_utf8(digits(hex, 2).map(|byte| byte as u8).collect())?)
}

fn ranges(list: &str) -> Vec<Range<usize>> {
    let edges = |range: &str| range.split_once('-').and_then(|(a, b)| Some(a.parse().ok()?..b.parse().ok()?));
    list.split(',').filter_map(edges).collect()
}

fn hex(text: &str) -> String {
    text.bytes().map(|byte| format!("{byte:02x}")).collect()
}

fn show(range: &Range<usize>) -> String {
    format!("{}-{}", range.start, range.end)
}

fn show_pairs(pairs: Pairs) -> String {
    let each = |run: &loom_text_tools::Run| (0..run.count).map(|at| (run.old + at, run.new + at)).collect::<Vec<_>>();
    let pairs: Vec<_> = pairs.runs().iter().flat_map(each).collect();
    list(&pairs, ",", |(old, new)| format!("{old}-{new}"))
}

fn list<T>(items: &[T], separator: &str, show: impl FnMut(&T) -> String) -> String {
    items.iter().map(show).collect::<Vec<_>>().join(separator)
}

struct Run<W> {
    rounds: Option<usize>,
    batch: usize,
    output: W,
}

impl<W: Write> Run<W> {
    fn run<T>(&mut self, work: impl Fn() -> T, show: impl FnOnce(T) -> String) -> io::Result<()> {
        let Some(rounds) = self.rounds else { return writeln!(self.output, "{}", show(work())) };
        let mut times = Vec::new();
        for _ in 0..rounds {
            let start = Instant::now();
            for _ in 0..self.batch {
                black_box(work());
            }
            times.push(start.elapsed().as_nanos());
        }
        times.sort_unstable();
        match times.last() {
            Some(worst) => writeln!(self.output, "{} {worst}", times[rounds / 2]),
            None => writeln!(self.output),
        }
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let rounds = std::env::args().nth(1).map(|n| n.parse()).transpose()?;
    let batch = std::env::args().nth(2).map_or(Ok(1), |n| n.parse())?;
    let mut run = Run { rounds, batch, output: BufWriter::new(io::stdout().lock()) };
    for line in io::stdin().lock().lines() {
        let line = line?;
        let fields: Vec<&str> = line.split(' ').collect();
        match fields[..] {
            ["links", text] => {
                let text = units(text);
                run.run(|| links(&text), |found| list(&found, " ", show))?;
            }
            ["tail", start, end, text] => {
                let (text, range) = (units(text), start.parse()?..end.parse()?);
                run.run(|| has_complete_tail(&text, range.clone()), |complete| complete.to_string())?;
            }
            ["markdown", bold, text] => {
                let (text, bold) = (string(text)?, bold == "1");
                run.run(
                    || (needs_parsing(&text, bold), parse(&text, bold)),
                    |(needs, found)| {
                        let links = list(&found.links, ",", |link| show(&link.range) + "=" + &hex(&link.target));
                        format!("{needs} {} {} {links}", hex(&found.text), list(&found.bold, ",", show))
                    },
                )?;
            }
            ["runs", keep, text] => {
                let text = string(text)?;
                run.run(
                    || {
                        let mut runs = Vec::new();
                        each_run(&text, keep == "1", |run, target| {
                            runs.push((run.to_owned(), target.map(str::to_owned)))
                        });
                        runs
                    },
                    |runs| {
                        list(&runs, ",", |(run, target)| hex(run) + "=" + &target.as_deref().map_or("-".into(), hex))
                    },
                )?;
            }
            ["template", values, text, links] => {
                let (values, text) = (values.split(',').map(string).collect::<Result<Vec<_>, _>>()?, string(text)?);
                run.run(
                    || {
                        let mut template = Template::new(&"0".repeat(32));
                        let markers: Vec<String> = values.iter().map(|value| template.insert(value)).collect();
                        let marker =
                            |letter: char| (letter as usize).checked_sub(0xE000).and_then(|i| markers.get(i).cloned());
                        let text: String = text.chars().map(|c| marker(c).unwrap_or(c.into())).collect();
                        (template.substituted(&text), template.plain_runs(&text, links == "1"))
                    },
                    |(text, runs)| {
                        let runs = runs.iter().map(|(run, bold)| hex(run) + if *bold { "b" } else { "p" });
                        let shown = std::iter::once(hex(&text)).chain(runs).collect::<Vec<_>>().join(",");
                        shown.replace(&hex(&("LMMDVALUE".to_owned() + &"0".repeat(32))), "@")
                    },
                )?;
            }
            ["spans", code, text] => {
                let (text, code) = (units(text), ranges(code));
                run.run(
                    || marks(&text, &code),
                    |found| list(&found, ",", |m| format!("{}:{}:{}:{}", m.open, m.close, show(&m.target), m.end)),
                )?;
            }
            ["needs", texts] => {
                let texts = texts.split(',').map(string).collect::<Result<Vec<_>, _>>()?;
                run.run(
                    || texts.iter().map(|text| needs_parsing(text, true)).collect::<Vec<_>>(),
                    |needs| needs.iter().map(|&needs| if needs { '1' } else { '0' }).collect(),
                )?;
            }
            ["clusters", start, count, text] => {
                let (text, start) = (units(text), start.parse::<usize>()?);
                let range = start..start + count.parse::<usize>()?;
                run.run(
                    || clusters(&text, range.clone()),
                    |found| {
                        let letter = |kind| match kind {
                            Kind::Word => "w",
                            Kind::Space => "s",
                            Kind::Mark => "m",
                        };
                        list(&found, ",", |(range, kind)| format!("{}+{}{}", range.start, range.len(), letter(*kind)))
                    },
                )?;
            }
            ["window", spaces, old, new] => {
                let (old, new) = (units(old), units(new));
                run.run(|| window(&old, &new, spaces == "1"), |found| show(&found.old) + " " + &show(&found.new))?;
            }
            ["pairs", old, new] => {
                let (old, new) = (units(old), units(new));
                run.run(|| pairs(&old, &new), show_pairs)?;
            }
            ["part", old, new, edges] => {
                let (old, new) = (units(old), units(new));
                let edges: Vec<usize> = edges.split(',').map(str::parse).collect::<Result<_, _>>()?;
                let window = Window { old: edges[0]..edges[1], new: edges[2]..edges[3] };
                run.run(|| pairs_in(&old, &new, &window), show_pairs)?;
            }
            ["space", text] => {
                let text = units(text);
                run.run(
                    || (0..text.len()).map(|at| is_space_unit(&text, at)).collect::<Vec<_>>(),
                    |found| found.iter().map(|&space| if space { '1' } else { '0' }).collect(),
                )?;
            }
            ["kind", value] => {
                let letter = u32::from_str_radix(value, 16).ok().and_then(char::from_u32).unwrap_or_default();
                let texts = [format!("**{letter}"), format!("{letter}**")];
                run.run(
                    || texts.iter().all(|text| needs_parsing(text, true)),
                    |apart| if apart { "apart" } else { "joined" }.into(),
                )?;
            }
            _ => return Err(line.into()),
        }
    }
    Ok(())
}
