#![forbid(unsafe_code)]
use loom_runtime::binary::DecodeProfile;
use loom_runtime::display::MaskOperand;
use loom_runtime::document::decode;
use loom_runtime::model::{SlotId, Trust};
use loom_runtime::session::{Event, Input, Session};
use std::io::{self, BufRead};

fn run() -> Option<()> {
    let fixture = include_str!("../tests/fixtures/looks.txt").trim();
    let bytes = fixture
        .as_bytes()
        .chunks_exact(2)
        .map(|s| u8::from_str_radix(std::str::from_utf8(s).ok()?, 16).ok())
        .collect::<Option<Vec<_>>>()?;
    for line in io::stdin().lock().lines() {
        let mut session =
            Session::open(decode(&bytes, DecodeProfile::Bundled).ok()?, Trust::App).ok()?;
        let line = line.ok()?;
        let mut parts = line.split_whitespace();
        let name = parts.next()?;
        let mut word = || Some(f64::from_bits(u64::from_str_radix(parts.next()?, 16).ok()?));
        let (width, time, x, band, alpha, period) =
            (word()?, word()?, word()?, word()?, word()?, word()?);
        let fields = [
            ("value", Input::Text(name)),
            ("band", Input::Double(band)),
            ("alpha", Input::Double(alpha)),
            ("period", Input::Double(period)),
        ];
        session
            .step(&[Event::Set(SlotId(3), Input::Record(&fields))])
            .ok()?;
        let operand = MaskOperand::resolve(session.values(), *session.state().get(3)?).ok()?;
        if let Some(band) = operand.and_then(|op| op.at(width, time)) {
            println!(
                "{} {} {} {} {}",
                band.center.to_bits(),
                band.reach.to_bits(),
                band.middle.to_bits(),
                band.rest.to_bits(),
                band.alpha(x).to_bits()
            );
        } else {
            println!("-");
        }
    }
    Some(())
}

fn benchmark() -> Option<()> {
    let masks = [
        MaskOperand::Sweep {
            thinking: false,
            band: Some(96.),
            alpha: 0.625,
            period: 1.25,
        },
        MaskOperand::Sweep {
            thinking: true,
            band: Some(96.),
            alpha: 0.625,
            period: 1.25,
        },
        MaskOperand::Shimmer,
    ];
    let start = std::time::Instant::now();
    let mut checksum = 0_u64;
    for frame in 0..120 {
        for index in 0..10000 {
            let width = 80. + (index % 521) as f64;
            let mask = masks[index % 3].at(width, f64::from(frame) / 60.)?;
            checksum = checksum.wrapping_add(mask.alpha(((index * 17) % 541) as f64).to_bits());
        }
    }
    println!("{checksum} {}", start.elapsed().as_nanos());
    Some(())
}

fn main() {
    let result = if std::env::args().nth(1).as_deref() == Some("--bench") {
        benchmark()
    } else {
        run()
    };
    if result.is_none() {
        std::process::exit(1)
    }
}
