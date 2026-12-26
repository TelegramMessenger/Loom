mod cases;
mod measure;
mod support;

use std::env;
use std::io::{Write, stdout};
use support::{Random, Record};

fn main() {
    let arguments: Vec<String> = env::args().collect();
    let number = |index: usize| arguments[index].parse::<u64>().unwrap();
    if arguments[1] == "measure" {
        measure::measure(&arguments[2], number(3));
        return;
    }
    let run = cases::part(&arguments[1]);
    let mut lines = stdout().lock();
    for case in number(2)..number(2) + number(3) {
        let mut random = Random::new(case);
        let mut record = Record::new(arguments.len() > 4);
        run(&mut random, &mut record);
        let Record { frames, values, rests, restless, hash, .. } = record;
        writeln!(lines, "{case} {} {frames} {values} {rests} {restless} {hash:x}", random.level).unwrap();
    }
}
