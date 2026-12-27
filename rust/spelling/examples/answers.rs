#![forbid(unsafe_code)]

use loom_spelling::{Dictionary, Script, Word, choice, finished, may_change, surroundings, words};
use std::{
    env,
    error::Error,
    fs,
    hint::black_box,
    io::{self, BufWriter, Write},
    time::Instant,
};

fn decode_word(line: &[u8]) -> String {
    if let Some(rest) = line.strip_prefix(b"=u16:") {
        let text = String::from_utf8_lossy(rest);
        let units: Vec<u16> = text
            .split(' ')
            .filter(|part| !part.is_empty())
            .filter_map(|part| u16::from_str_radix(part, 16).ok())
            .collect();
        return String::from_utf16_lossy(&units);
    }
    String::from_utf8_lossy(line).into_owned()
}

fn read_words(path: &str) -> Result<Vec<String>, Box<dyn Error>> {
    let bytes = fs::read(path)?;
    let mut words = Vec::new();
    let mut start = 0;
    for (index, &byte) in bytes.iter().enumerate() {
        if byte == b'\n' {
            let end = if index > start && bytes[index - 1] == b'\r' {
                index - 1
            } else {
                index
            };
            words.push(decode_word(&bytes[start..end]));
            start = index + 1;
        }
    }
    if start < bytes.len() {
        let end = if bytes[bytes.len() - 1] == b'\r' {
            bytes.len() - 1
        } else {
            bytes.len()
        };
        words.push(decode_word(&bytes[start..end]));
    }
    Ok(words)
}

fn write_escaped(out: &mut impl Write, text: &str) -> io::Result<()> {
    for ch in text.chars() {
        match ch {
            '\\' => out.write_all(b"\\\\")?,
            '\t' => out.write_all(b"\\t")?,
            '\n' => out.write_all(b"\\n")?,
            '\r' => out.write_all(b"\\r")?,
            _ => write!(out, "{ch}")?,
        }
    }
    Ok(())
}

fn write_times(out: &mut impl Write, label: &str, times: &[f64]) -> io::Result<()> {
    write!(out, "{label}")?;
    for &seconds in times {
        write!(out, " {seconds:.6}")?;
    }
    writeln!(out)
}

fn script_name(script: Script) -> &'static str {
    match script {
        Script::Latin => "latin",
        Script::Greek => "greek",
        Script::Cyrillic => "cyrillic",
        Script::Armenian => "armenian",
        Script::Hebrew => "hebrew",
        Script::Arabic => "arabic",
        Script::Devanagari => "devanagari",
        Script::Bengali => "bengali",
        Script::Gurmukhi => "gurmukhi",
        Script::Gujarati => "gujarati",
        Script::Tamil => "tamil",
        Script::Telugu => "telugu",
        Script::Kannada => "kannada",
        Script::Malayalam => "malayalam",
        Script::Sinhala => "sinhala",
        Script::Georgian => "georgian",
        Script::Hangul => "hangul",
    }
}

fn write_hex_units(out: &mut impl Write, units: &[u16]) -> io::Result<()> {
    for (index, &unit) in units.iter().enumerate() {
        if index > 0 {
            out.write_all(b",")?;
        }
        write!(out, "{unit:04x}")?;
    }
    Ok(())
}

fn write_word_item(out: &mut impl Write, word: &Word) -> io::Result<()> {
    write!(
        out,
        "{}..{}:{}:",
        word.range.start,
        word.range.end,
        script_name(word.script)
    )?;
    write_hex_units(out, &word.letters)?;
    if !word.parts.is_empty() {
        out.write_all(b"[")?;
        for (index, part) in word.parts.iter().enumerate() {
            if index > 0 {
                out.write_all(b";")?;
            }
            write!(
                out,
                "{}..{}:",
                part.range.start, part.range.end
            )?;
            write_hex_units(out, &part.letters)?;
        }
        out.write_all(b"]")?;
    }
    Ok(())
}

fn run_text(args: &[String]) -> Result<(), Box<dyn Error>> {
    if args.len() != 1 {
        return Err("usage: --text <cases>".into());
    }
    let content = fs::read_to_string(&args[0])?;
    let mut out = BufWriter::new(io::stdout().lock());
    for line in content.lines() {
        let fields: Vec<&str> = line.split('\t').collect();
        match fields.first().copied() {
            Some("W") => {
                let start: usize = fields[1].parse()?;
                let end: usize = fields[2].parse()?;
                let units: Vec<u16> = fields[3]
                    .split(' ')
                    .filter(|part| !part.is_empty())
                    .map(|part| u16::from_str_radix(part, 16))
                    .collect::<Result<_, _>>()?;
                let found = words(&units, start..end);
                out.write_all(b"W")?;
                for item in &found {
                    out.write_all(b"\t")?;
                    write_word_item(&mut out, item)?;
                }
                out.write_all(b"\n")?;
                let around = surroundings(&units, start..end);
                writeln!(out, "S\t{}..{}", around.start, around.end)?;
                match finished(&units) {
                    Some(done) => {
                        write!(out, "F\t{}\t", u8::from(done.starts_sentence))?;
                        write_word_item(&mut out, &done.word)?;
                        out.write_all(b"\n")?;
                    }
                    None => out.write_all(b"F\t-\n")?,
                }
            }
            Some("C") => {
                let word = decode_word(fields[1].as_bytes());
                let starts_sentence = fields[2] == "1";
                let found: Vec<String> = fields[3..]
                    .iter()
                    .map(|field| decode_word(field.as_bytes()))
                    .collect();
                write!(out, "C\t{}\t", u8::from(may_change(&word, starts_sentence)))?;
                match choice(&word, &found) {
                    Some(picked) => write_escaped(&mut out, &picked)?,
                    None => out.write_all(b"-")?,
                }
                out.write_all(b"\n")?;
            }
            _ => {}
        }
    }
    out.flush()?;
    Ok(())
}

fn run_accepts_only(args: &[String]) -> Result<(), Box<dyn Error>> {
    if args.len() != 3 {
        return Err("usage: --accepts-only <aff> <dic> <words>".into());
    }
    let aff = fs::read(&args[0])?;
    let dic = fs::read(&args[1])?;
    let words = read_words(&args[2])?;
    let mut out = BufWriter::new(io::stdout().lock());
    let Some(dictionary) = Dictionary::read(&aff, &dic) else {
        writeln!(out, "!invalid")?;
        out.flush()?;
        return Ok(());
    };
    writeln!(out, "ok {}", dictionary.word_count())?;
    for word in &words {
        out.write_all(if dictionary.accepts(word) { b"1\n" } else { b"0\n" })?;
    }
    out.flush()?;
    Ok(())
}

fn run_time(args: &[String]) -> Result<(), Box<dyn Error>> {
    if args.len() != 4 && args.len() != 5 {
        return Err("usage: --time <aff> <dic> <accepts-words> <suggest-words> [runs]".into());
    }
    let runs: usize = if args.len() == 5 {
        args[4].parse()?
    } else {
        5
    };
    if runs == 0 {
        return Err("runs must be positive".into());
    }
    let aff = fs::read(&args[0])?;
    let dic = fs::read(&args[1])?;
    let accepts_words = read_words(&args[2])?;
    let suggest_words = read_words(&args[3])?;

    let mut dictionary = None;
    let mut read_times = Vec::with_capacity(runs);
    let mut word_count = 0;
    for _ in 0..runs {
        drop(dictionary.take());
        let start = Instant::now();
        let built = Dictionary::read(&aff, &dic).ok_or("invalid dictionary")?;
        read_times.push(start.elapsed().as_secs_f64());
        word_count = built.word_count();
        dictionary = Some(built);
    }
    drop(aff);
    drop(dic);
    let active = dictionary.ok_or("missing dictionary")?;

    let mut accepts_times = Vec::with_capacity(runs);
    let mut accepted_last = 0usize;
    let mut accepted_total = 0usize;
    for _ in 0..runs {
        let start = Instant::now();
        let mut hits = 0usize;
        for word in &accepts_words {
            if black_box(active.accepts(word)) {
                hits += 1;
            }
        }
        accepts_times.push(start.elapsed().as_secs_f64());
        accepted_last = hits;
        accepted_total += hits;
    }

    let mut suggest_times = Vec::with_capacity(runs);
    let mut suggest_last = 0usize;
    let mut suggest_total = 0usize;
    for _ in 0..runs {
        let start = Instant::now();
        let mut count = 0usize;
        for word in &suggest_words {
            count += black_box(active.suggestions(word, 8)).len();
        }
        suggest_times.push(start.elapsed().as_secs_f64());
        suggest_last = count;
        suggest_total += count;
    }

    let mut out = BufWriter::new(io::stdout().lock());
    write_times(&mut out, "read", &read_times)?;
    write_times(&mut out, "accepts", &accepts_times)?;
    write_times(&mut out, "suggestions", &suggest_times)?;
    writeln!(
        out,
        "counts {word_count} {accepted_last} {suggest_last} {accepted_total} {suggest_total}"
    )?;
    out.flush()?;
    Ok(())
}

fn run_compare(args: &[String]) -> Result<(), Box<dyn Error>> {
    if args.len() != 3 {
        return Err("usage: <aff> <dic> <words>".into());
    }
    let aff = fs::read(&args[0])?;
    let dic = fs::read(&args[1])?;
    let words = read_words(&args[2])?;
    let mut out = BufWriter::new(io::stdout().lock());
    let Some(dictionary) = Dictionary::read(&aff, &dic) else {
        writeln!(out, "!invalid")?;
        out.flush()?;
        return Ok(());
    };
    writeln!(out, "ok {}", dictionary.word_count())?;
    for word in &words {
        out.write_all(if dictionary.accepts(word) { b"1" } else { b"0" })?;
        for suggestion in dictionary.suggestions(word, 8) {
            out.write_all(b"\t")?;
            write_escaped(&mut out, &suggestion)?;
        }
        out.write_all(b"\n")?;
    }
    out.flush()?;
    Ok(())
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("--time") => run_time(&args[1..]),
        Some("--accepts-only") => run_accepts_only(&args[1..]),
        Some("--text") => run_text(&args[1..]),
        _ => run_compare(&args),
    }
}
