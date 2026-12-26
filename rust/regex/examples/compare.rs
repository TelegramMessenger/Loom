use loom_regex::{Cache, Filter, evaluation_cost, extract, find_all, matches, problem};
use std::hint::black_box;
use std::io::{self, BufRead, BufWriter, Write};
use std::time::Instant;

type Failure = Box<dyn std::error::Error>;

struct Case {
    mode: char,
    pattern: String,
    text: String,
    limit: i64,
    group: i64,
    is_kept: bool,
}

fn text(hex: &str) -> Result<String, Failure> {
    let bytes =
        hex.as_bytes().as_chunks::<2>().0.iter().map(|pair| Ok(u8::from_str_radix(std::str::from_utf8(pair)?, 16)?));
    Ok(String::from_utf8(bytes.collect::<Result<_, Failure>>()?)?)
}

fn hex(text: &str) -> String {
    text.bytes().fold("=".to_string(), |hex, byte| hex + &format!("{byte:02x}"))
}

impl Case {
    fn new(line: &str) -> Result<Case, Failure> {
        let fields: Vec<&str> = line.split(' ').collect();
        let [mode, pattern, input, limit, group, cache] = fields[..] else { return Err("fields".into()) };
        Ok(Case {
            mode: mode.chars().next().ok_or("mode")?,
            pattern: text(pattern)?,
            text: text(input)?,
            limit: limit.parse()?,
            group: group.parse()?,
            is_kept: cache == "kept",
        })
    }

    fn matches(&self, cache: &Cache) -> Option<bool> {
        if self.is_kept { cache.matches(&self.text, &self.pattern) } else { matches(&self.text, &self.pattern) }
    }

    fn extract(&self, cache: &Cache) -> Option<&str> {
        if self.is_kept {
            cache.extract(&self.text, &self.pattern, self.group)
        } else {
            extract(&self.text, &self.pattern, self.group)
        }
    }

    fn find_all(&self, cache: &Cache) -> Option<Vec<&str>> {
        if self.is_kept {
            cache.find_all(&self.text, &self.pattern, self.limit, self.group)
        } else {
            find_all(&self.text, &self.pattern, self.limit, self.group)
        }
    }

    fn answer(&self, cache: &Cache) -> String {
        let answer = match self.mode {
            'm' => self.matches(cache).map(|found| u8::from(found).to_string()),
            'e' => self.extract(cache).map(hex),
            'f' => self.find_all(cache).map(|found| found.into_iter().map(hex).collect::<String>() + "."),
            't' => Filter::new(&self.pattern)
                .map(|filter| format!("{} {}", filter.admits(self.text.len()), filter.matches(&self.text))),
            'c' => Some(evaluation_cost(self.limit as usize, &self.pattern).to_string()),
            _ => problem(&self.pattern).as_deref().map(hex),
        };
        answer.unwrap_or("-".into())
    }

    fn work(&self, cache: &Cache, filter: Option<&Filter>) -> usize {
        match self.mode {
            'm' => usize::from(self.matches(cache) == Some(true)),
            'e' => self.extract(cache).map_or(0, str::len),
            'f' => self.find_all(cache).map_or(0, |found| found.len()),
            't' => usize::from(filter.is_some_and(|filter| filter.matches(&self.text))),
            'c' => evaluation_cost(self.limit as usize, &self.pattern),
            _ => problem(&self.pattern).map_or(0, |message| message.len()),
        }
    }

    fn time(&self) -> String {
        let (cache, filter) = (Cache::default(), Filter::new(&self.pattern).filter(|_| self.mode == 't'));
        let run = |count: usize| {
            let start = Instant::now();
            for _ in 0..count {
                black_box(black_box(self).work(&cache, filter.as_ref()));
            }
            start.elapsed().as_nanos() as f64
        };
        let mut count = 1;
        while run(count) < 2e6 {
            count *= 2;
        }
        let samples: Vec<String> = (0..5).map(|_| (run(count) / count as f64).to_string()).collect();
        samples.join(" ")
    }
}

fn main() -> Result<(), Failure> {
    let mode = std::env::args().nth(1);
    let mut output = BufWriter::new(io::stdout().lock());
    let mut lines = io::stdin().lock().lines();
    if mode.as_deref() == Some("keep") {
        let pattern = lines.next().ok_or("pattern")??;
        let caches: Vec<Cache> = (0..20000).map(|_| Cache::default()).collect();
        caches.iter().for_each(|cache| {
            black_box(cache.extract("", &pattern, 0));
        });
        writeln!(output, "{}", caches.len())?;
        return Ok(());
    }
    let cache = Cache::default();
    for line in lines {
        let case = Case::new(&line?)?;
        writeln!(output, "{}", if mode.is_some() { case.time() } else { case.answer(&cache) })?;
    }
    Ok(())
}
