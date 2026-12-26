#[path = "../../src/disc.rs"]
mod disc;

use disc::{Best, Candidates, Nearest, Placement, Request, Term, Weighted, noise, place};
use std::io::{self, BufWriter, Write};

fn values(output: &mut impl Write, fields: &[f64]) -> io::Result<()> {
    for value in fields {
        write!(output, " {:016x}", value.to_bits())?;
    }
    Ok(())
}

fn emit(
    input: &mut impl Write,
    output: &mut impl Write,
    size: [f64; 2],
    candidates: Candidates<'_>,
    rects: &[[f64; 4]],
    discs: &[[f64; 3]],
    request: Request<'_>,
) -> io::Result<()> {
    let kind = match &request {
        Request::Nearest(_) => "N",
        Request::Best(_) => "B",
    };
    write!(input, "{kind}")?;
    values(input, &size)?;
    match &candidates {
        Candidates::Grid { step, margin } => {
            write!(input, " G")?;
            values(input, &[*step, *margin])?;
        }
        Candidates::Points(points) => {
            write!(input, " P {}", points.len())?;
            for point in *points {
                values(input, point)?;
            }
        }
    }
    write!(input, " {}", rects.len())?;
    for rect in rects {
        values(input, rect)?;
    }
    write!(input, " {}", discs.len())?;
    for disc in discs {
        values(input, disc)?;
    }
    let terms = match &request {
        Request::Nearest(p) => {
            values(input, &p.target)?;
            values(input, &[p.inset, p.clearance])?;
            if let Some(reach) = p.reach {
                write!(input, " 1")?;
                values(input, &[reach])?;
            } else {
                write!(input, " 0")?;
            }
            p.terms
        }
        Request::Best(p) => {
            values(input, &[p.limit, p.minimum])?;
            values(input, &p.room)?;
            values(input, &p.ease)?;
            p.terms
        }
    };
    write!(input, " {}", terms.len())?;
    for term in terms {
        values(input, &[term.weight, term.times])?;
        match term.term {
            Term::Size => write!(input, " S")?,
            Term::Distance(point) => {
                write!(input, " D")?;
                values(input, &point)?;
            }
            Term::Room(cap) => {
                write!(input, " R")?;
                values(input, &[cap])?;
            }
            Term::Gap {
                spacing,
                overlap,
                cap,
            } => {
                write!(input, " G")?;
                values(input, &[spacing, overlap, cap])?;
            }
            Term::Balance(point) => {
                write!(input, " B")?;
                values(input, &point)?;
            }
            Term::Align(width) => {
                write!(input, " A")?;
                values(input, &[width])?;
            }
            Term::Noise(seed) => write!(input, " N {seed}")?,
        }
    }
    writeln!(input)?;

    match place(size, candidates, rects, discs, request) {
        Some(Placement::Nearest(point)) => {
            write!(output, "N")?;
            values(output, &point)?;
        }
        Some(Placement::Best(point)) => {
            write!(output, "B")?;
            values(output, &point)?;
        }
        None => write!(output, "-")?,
    }
    writeln!(output)
}

fn main() -> io::Result<()> {
    let mut input = BufWriter::new(io::stdout().lock());
    let mut output = BufWriter::new(io::stderr().lock());
    for seed in [i64::MIN, i64::MAX, -1, 0, 1]
        .into_iter()
        .chain(-1_000..1_000)
    {
        writeln!(input, "R {seed}")?;
        writeln!(output, "R {:016x}", noise(seed).to_bits())?;
    }
    let nearest = |reach, clearance| {
        Request::Nearest(Nearest {
            target: [0.0; 2],
            reach,
            inset: 5.0,
            clearance,
            terms: &[],
        })
    };
    let point = [[30.0_f64, 20.0_f64]];
    let reach = 30.0_f64.hypot(20.0);
    for (limit, clearance, radius) in [
        (Some(reach), 5.0, 13.0),
        (Some(reach.next_down()), 5.0, 13.0),
        (None, 5.0_f64.next_up(), 13.0),
        (None, 5.0, 13.0_f64.next_up()),
        (Some(f64::NAN), 5.0, 13.0),
    ] {
        emit(
            &mut input,
            &mut output,
            [100.0, 60.0],
            Candidates::Points(&point),
            &[[33.0, 24.0, 10.0, 10.0]],
            &[[18.0, 15.0, radius]],
            nearest(limit, clearance),
        )?;
    }
    for (size, step, margin) in [
        ([360.0, 220.0], 0.5, 10.0),
        ([1.0, 1e12], 1.0, 0.0),
        ([4e19; 2], 1.0, 2e19),
        ([360.0, 220.0], 1.0, 1e19),
        ([100.0, 60.0], 0.0, 0.0),
        ([100.0, 60.0], 1.0, 0.0),
        ([1.0, 20000.0], 1.0, 0.5),
    ] {
        emit(
            &mut input,
            &mut output,
            size,
            Candidates::Grid { step, margin },
            &[],
            &[],
            nearest(None, 0.0),
        )?;
    }
    emit(
        &mut input,
        &mut output,
        [100.0, 60.0],
        Candidates::Points(&[[f64::NAN, 1.0]]),
        &[],
        &[],
        nearest(None, 0.0),
    )?;
    emit(
        &mut input,
        &mut output,
        [100.0, 60.0],
        Candidates::Points(&point),
        &[[0.0; 4]; 65],
        &[],
        nearest(None, 0.0),
    )?;
    for (limit, minimum, room, ease) in [
        (f64::NAN, 0.0, [1.0; 3], [1.0, 0.0, 1.0]),
        (1.0, f64::NAN, [1.0; 3], [1.0, 0.0, 1.0]),
        (1.0, 0.0, [0.0, 1.0, 1.0], [1.0, 0.0, 0.0]),
        (1.0, 0.0, [1.0; 3], [1.0, 1.0, -0.0]),
        (-0.0, -0.0, [1.0; 3], [1.0, 0.0, 1.0]),
    ] {
        emit(
            &mut input,
            &mut output,
            [100.0, 60.0],
            Candidates::Points(&[[-0.0, 0.0], [30.0, 20.0]]),
            &[],
            &[],
            Request::Best(Best {
                limit,
                minimum,
                room,
                ease,
                terms: &[Weighted {
                    term: Term::Size,
                    weight: 1.0,
                    times: 1.0,
                }],
            }),
        )?;
    }
    let term = Weighted {
        term: Term::Gap {
            spacing: 1.0,
            overlap: 1.0,
            cap: 1.0,
        },
        weight: 1.0,
        times: 1.0,
    };
    let many = [term; 16];
    emit(
        &mut input,
        &mut output,
        [400.0; 2],
        Candidates::Grid {
            step: 3.0,
            margin: 0.0,
        },
        &[],
        &[[10.0, 10.0, 1.0]; 64],
        Request::Best(Best {
            limit: 1.0,
            minimum: 0.0,
            room: [1.0; 3],
            ease: [1.0, 0.0, 1.0],
            terms: &many,
        }),
    )?;
    for seed in 0..120_i64 {
        for unit in [1.0, 1e-160, 1e150] {
            let size = [100.0 * unit, 60.0 * unit];
            let mut state = seed * 1009;
            let mut next = |limit| {
                state += 1;
                noise(state) * limit
            };
            let points: Vec<_> = (0..150)
                .map(|_| [next(100.0) * unit, next(60.0) * unit])
                .collect();
            let rects: Vec<_> = (0..seed % 4)
                .map(|_| {
                    [
                        next(70.0) * unit,
                        next(40.0) * unit,
                        next(25.0) * unit,
                        next(15.0) * unit,
                    ]
                })
                .collect();
            let discs: Vec<_> = (0..seed % 7)
                .map(|_| [next(100.0) * unit, next(60.0) * unit, next(1.5)])
                .collect();
            for bounded in [false, true] {
                let terms = [
                    Weighted {
                        term: Term::Gap {
                            spacing: 30.0 * unit,
                            overlap: 2.5,
                            cap: 25.0 * unit,
                        },
                        weight: 1.2,
                        times: 1.0,
                    },
                    Weighted {
                        term: Term::Size,
                        weight: 0.9,
                        times: 80.0,
                    },
                    Weighted {
                        term: Term::Room(80.0 * unit),
                        weight: 0.2,
                        times: 1.0,
                    },
                    Weighted {
                        term: Term::Balance([50.0 * unit, 30.0 * unit]),
                        weight: -0.35,
                        times: 1.0,
                    },
                    Weighted {
                        term: Term::Align(9.0 * unit),
                        weight: -80.0,
                        times: 0.08,
                    },
                    Weighted {
                        term: Term::Distance([25.0 * unit, 8.0 * unit]),
                        weight: -0.04,
                        times: 1.0,
                    },
                    Weighted {
                        term: Term::Noise(i64::MAX.wrapping_sub(seed)),
                        weight: 10.0,
                        times: 1.0,
                    },
                ];
                let candidates = if seed % 2 == 0 {
                    Candidates::Points(&points)
                } else {
                    Candidates::Grid {
                        step: 5.0 * unit,
                        margin: unit,
                    }
                };
                emit(
                    &mut input,
                    &mut output,
                    size,
                    candidates,
                    &rects,
                    &discs,
                    Request::Best(Best {
                        limit: 1.05,
                        minimum: if bounded { 0.38 } else { 0.0 },
                        room: [20.0 * unit, 18.0 * unit, 10.0 * unit],
                        ease: [0.9, 0.1, 14.0 * unit],
                        terms: &terms,
                    }),
                )?;
                emit(
                    &mut input,
                    &mut output,
                    size,
                    Candidates::Points(&points),
                    &rects,
                    &discs,
                    Request::Nearest(Nearest {
                        target: [50.0 * unit, 30.0 * unit],
                        reach: bounded.then_some(10.0 * unit),
                        inset: unit,
                        clearance: 3.0 * unit,
                        terms: &[],
                    }),
                )?;
            }
        }
    }
    input.flush()?;
    output.flush()
}
