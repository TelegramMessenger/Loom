use loom_text_tools::{has_complete_tail, links};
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

fn show(range: &Range<usize>) -> String {
    format!("{}-{}", range.start, range.end)
}

fn list<T>(items: &[T], separator: &str, show: impl FnMut(&T) -> String) -> String {
    items.iter().map(show).collect::<Vec<_>>().join(separator)
}

struct Run<W> {
    rounds: Option<usize>,
    output: W,
}

impl<W: Write> Run<W> {
    fn run<T>(&mut self, work: impl Fn() -> T, show: impl FnOnce(T) -> String) -> io::Result<()> {
        let Some(rounds) = self.rounds else { return writeln!(self.output, "{}", show(work())) };
        let mut times = Vec::new();
        for _ in 0..rounds {
            let start = Instant::now();
            black_box(work());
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
    let mut run = Run { rounds, output: BufWriter::new(io::stdout().lock()) };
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
            ["age", _] => run.run(|| (), |()| String::new())?,
            _ => return Err(line.into()),
        }
    }
    Ok(())
}
