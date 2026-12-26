mod cases;
mod measure;
mod support;

use std::env;
use std::io::{Write, stdout};
use std::sync::atomic::{AtomicU64, Ordering};
use support::{Random, Record, watch};

static CURRENT: AtomicU64 = AtomicU64::new(0);

fn main() {
    let arguments: Vec<String> = env::args().collect();
    let number = |index: usize| arguments[index].parse::<u64>().unwrap();
    if arguments[1] == "measure" {
        measure::measure(&arguments[2], number(3));
        return;
    }
    let run = cases::part(&arguments[1]);
    let mut lines = stdout().lock();
    watch(&CURRENT);
    for case in number(2)..number(2) + number(3) {
        CURRENT.store(case, Ordering::Relaxed);
        let mut random = Random::new(case);
        let mut record = Record::new(arguments.len() > 4);
        run(&mut random, &mut record);
        let Record { frames, values, rests, restless, endless, shortened, hash, .. } = record;
        writeln!(lines, "{case} {} {frames} {values} {rests} {restless} {endless} {shortened} {hash:x}", random.level)
            .unwrap();
    }
}
