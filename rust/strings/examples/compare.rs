use loom_strings::{canonical, equal, less};
use std::io::{Read, Write, stdin, stdout};

fn text(hex: &str) -> String {
    hex.split(',')
        .filter(|part| !part.is_empty())
        .filter_map(|part| char::from_u32(u32::from_str_radix(part, 16).unwrap()))
        .collect()
}

fn main() {
    let mut input = String::new();
    stdin().read_to_string(&mut input).unwrap();
    let mut output = String::new();
    for line in input.lines() {
        let (a, b) = line.split_once(' ').unwrap();
        let (a, b) = (text(a), text(b));
        for answer in [equal(&a, &b), less(&a, &b), less(&b, &a), canonical(&a) == canonical(&b)] {
            output.push(if answer { '1' } else { '0' });
        }
        output.push('\n');
    }
    stdout().write_all(output.as_bytes()).unwrap();
}
