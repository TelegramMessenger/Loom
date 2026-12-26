mod common;

use common::{Json, assert_bits, assert_near};
use loom_motion::{BandGeometry, RubberBand};

struct Probe {
    name: &'static str,
    geometry: [f64; 4],
    coefficient: f64,
    start: f64,
    steps: &'static [([f64; 6], bool)],
}

const PROBES: &[Probe] = &[
    Probe {
        name: "crossing boundary",
        geometry: [0.0, 2000.0, 400.0, 0.0],
        coefficient: 0.075,
        start: 0.5,
        steps: &[([5.0, 600.0, 0.0, -0.5, -600.0, 4.5], false), ([5.0, 600.0, 0.0, -0.5, -0.0, 9.5], false)],
    },
    Probe {
        name: "zero delta keeps velocity",
        geometry: [0.0, 2000.0, 400.0, 0.0],
        coefficient: 0.075,
        start: 800.0,
        steps: &[
            ([0.0, 600.0, 800.0, 0.0, -600.0, 0.0], false),
            ([-0.0, -0.0, 800.0, 0.0, -0.0, 0.0], false),
            ([0.0, -600.0, 800.0, 0.0, 600.0, 0.0], false),
        ],
    },
    Probe {
        name: "zero delta while stretched",
        geometry: [0.0, 2000.0, 400.0, 0.0],
        coefficient: 0.075,
        start: -20.0,
        steps: &[([0.0, 600.0, -20.0, 0.0, -600.0, 0.0], true), ([0.0, -600.0, -20.0, 0.0, 600.0, 0.0], true)],
    },
    Probe {
        name: "beyond clip height",
        geometry: [0.0, 2000.0, 400.0, 0.0],
        coefficient: 0.075,
        start: -500.0,
        steps: &[
            ([5.0, 600.0, -399.0, 101.0, -600.0, 3200004.9999999497], true),
            ([-5.0, -600.0, -399.0, 101.0, -0.0, 3199999.9999999497], true),
            ([30.0, 0.0, -399.0, 101.0, -0.0, 3200029.9999999497], true),
        ],
    },
    Probe {
        name: "document within tolerance",
        geometry: [0.0, 400.00005, 400.0, 7.0],
        coefficient: 0.075,
        start: 7.0,
        steps: &[
            ([5.0, 600.0, 7.0, 0.0, -0.0, 5.0], false),
            ([5.0, 600.0, 7.0, 0.0, -0.0, 10.0], false),
            ([5.0, 600.0, 6.0, -1.0, -600.0, 1.6332497911448236], true),
            ([-20.0, -2400.0, 7.0, 0.0, 2400.0, -5.0], true),
        ],
    },
    Probe {
        name: "document past tolerance",
        geometry: [0.0, 400.0002, 400.0, 7.0],
        coefficient: 0.075,
        start: 0.0,
        steps: &[
            ([5.0, 600.0, 0.0, 0.0, -0.0, 5.0], false),
            ([5.0, 600.0, 0.0, 0.0, -0.0, 10.0], false),
            ([5.0, 600.0, -1.0, -1.0, -600.0, 1.6332497911448236], true),
            ([-20.0, -2400.0, 0.0, 0.0, 2400.0, -5.0], true),
        ],
    },
    Probe {
        name: "zero coefficient",
        geometry: [0.0, 2000.0, 400.0, 0.0],
        coefficient: 0.0,
        start: 0.0,
        steps: &[
            ([5.0, 600.0, 0.0, 0.0, -0.0, 5.0], false),
            ([5.0, 600.0, 0.0, 0.0, -0.0, 10.0], false),
            ([5.0, 600.0, 0.0, 0.0, -0.0, 15.0], false),
            ([5.0, 600.0, 0.0, 0.0, -0.0, 20.0], false),
            ([-30.0, 0.0, 10.0, 10.0, -0.0, 0.0], false),
        ],
    },
    Probe {
        name: "short document distinct origins",
        geometry: [17.25, 300.0, 400.0, 12.5],
        coefficient: 0.075,
        start: 12.5,
        steps: &[
            ([5.0, 600.0, 12.5, 0.0, -0.0, 5.0], false),
            ([5.0, 600.0, 12.5, 0.0, -0.0, 10.0], false),
            ([5.0, 600.0, 11.5, -1.0, -600.0, 1.6332497911448236], true),
            ([-5.0, -600.0, 11.5, -1.0, -0.0, -3.3667502088551764], true),
            ([-5.0, -600.0, 11.5, -1.0, -0.0, -8.366750208855176], true),
            ([-5.0, -600.0, 12.5, 0.0, 600.0, 0.0], true),
            ([-5.0, -600.0, 17.5, 5.0, 600.0, 0.0], false),
            ([-5.0, -600.0, 17.5, 5.0, -0.0, -5.0], true),
            ([-5.0, -600.0, 17.5, 5.0, -0.0, -10.0], true),
        ],
    },
    Probe {
        name: "fractional clip and origin",
        geometry: [3.5, 1234.5, 333.25, 0.0],
        coefficient: 0.075,
        start: -2.75,
        steps: &[
            ([0.6, 72.0, -2.5, 0.25, -72.0, 4.059327294998965], true),
            ([1.3, 156.0, -2.5, 0.25, -0.0, 5.3593272949989625], true),
            ([-4.1, -492.0, -2.5, 0.25, -0.0, 1.2593272949989682], true),
            ([17.9, 2148.0, -3.5, -0.75, -2148.0, 5.290208208841548], true),
            ([-60.2, -7224.0, -0.5, 2.25, 7224.0, -13.555174743823045], true),
        ],
    },
    Probe {
        name: "zero coefficient pre stretched",
        geometry: [0.0, 2000.0, 400.0, 0.0],
        coefficient: 0.0,
        start: -20.0,
        steps: &[([5.0, 600.0, 0.0, 20.0, -600.0, 405.0], true), ([-5.0, -600.0, 0.0, 20.0, -0.0, 400.0], false)],
    },
];

fn geometry([document_origin, document_height, clip_height, constrained_origin]: [f64; 4]) -> BandGeometry {
    BandGeometry { document_origin, document_height, clip_height, constrained_origin }
}

fn band(position: f64) -> RubberBand {
    RubberBand::new(BandGeometry::new(2000.0, 400.0), position)
}

#[test]
fn steps_match_appkit_bit_for_bit() {
    let fixture = Json::fixture("appkit-rubberband.json");
    let cases = fixture.get("cases").list();
    assert!(!cases.is_empty());
    for case in cases {
        let setup = case.get("setup");
        let frame = setup.get("documentFrame").numbers();
        let clip = setup.get("clippingSize").pair()[1];
        let constrained = setup.get("constrainedClippingOrigin").pair()[1];
        let start = setup.get("scrollPositionSetTo").pair()[1];
        let mut band = RubberBand::new(geometry([frame[1], frame[3], clip, constrained]), start);
        band.coefficient = setup.get("hyperbolicCoefficientSetTo").number();
        band.points_per_pixel = setup.get("pointsPerPixel").number();
        for (index, step) in case.get("steps").list().iter().enumerate() {
            band.add_delta(step.get("delta").pair()[1], step.get("velocity").pair()[1]);
            let place = format!("{} {index}", case.get("id").text());
            assert_bits(band.position(), step.get("scrollPosition").pair()[1], &place);
            assert_bits(band.filtered_delta(), step.get("filteredDelta").pair()[1], &place);
            assert_bits(band.filtered_velocity(), step.get("filteredVelocity").pair()[1], &place);
            assert_eq!(band.is_stretched(), step.get("isStretched").flag(), "{place}");
        }
    }
}

#[test]
fn live_probes_match_bit_for_bit() {
    for probe in PROBES {
        let mut band = RubberBand::new(geometry(probe.geometry), probe.start);
        band.coefficient = probe.coefficient;
        for ([delta, velocity, position, filtered_delta, filtered_velocity, overflow], is_stretched) in probe.steps {
            band.add_delta(*delta, *velocity);
            assert_bits(band.position(), *position, probe.name);
            assert_bits(band.filtered_delta(), *filtered_delta, probe.name);
            assert_bits(band.filtered_velocity(), *filtered_velocity, probe.name);
            assert_bits(band.overflow(), *overflow, probe.name);
            assert_eq!(band.is_stretched(), *is_stretched, "{}", probe.name);
        }
    }
}

#[test]
fn the_top_edge_follows_the_closed_form_with_a_carried_remainder() {
    let mut band = band(0.0);
    let mut pull = 0.0;
    for _ in 0..120 {
        band.add_delta(4.0, 480.0);
        pull += 4.0;
        let share: f64 = 1.0 - 1.0 / (1.0 + 0.075 * pull / 400.0);
        assert_eq!(band.position(), -(400.0 * share + 1e-9).floor());
    }
}

#[test]
fn the_first_step_past_the_end_is_free_and_carries_the_rest() {
    let mut first = band(1600.0);
    first.add_delta(-20.0, -2400.0);
    assert_eq!(first.position(), 1620.0);
    assert!(!first.is_stretched());
    first.add_delta(-20.0, -2400.0);
    assert!(first.position() < 1640.0 && first.is_stretched());

    let mut crossing = band(1590.0);
    crossing.add_delta(-30.0, -3600.0);
    assert_eq!((crossing.position(), crossing.overflow()), (1600.0, -20.0));
    assert!(!crossing.is_stretched());
    crossing.add_delta(-4.0, -480.0);
    assert_eq!(crossing.position(), 1624.0);
}

#[test]
fn the_first_whole_point_at_the_top_appears_after_about_13_points() {
    let mut band = band(0.0);
    let first = (0..10).position(|_| {
        band.add_delta(4.0, 480.0);
        band.position() != 0.0
    });
    assert_eq!(first, Some(3));
}

#[test]
fn the_velocity_is_zero_when_no_whole_point_moved() {
    let mut band = band(0.0);
    let mut seen = [false; 2];
    for _ in 0..40 {
        band.add_delta(4.0, 480.0);
        if band.is_stretched() {
            let moves = band.filtered_velocity() != 0.0;
            assert!(!moves || band.filtered_velocity() == -480.0);
            seen[usize::from(moves)] = true;
        }
    }
    assert_eq!(seen, [true, true]);
}

#[test]
fn a_reversal_stops_at_the_edge_and_carries_the_remainder() {
    let mut band = band(0.0);
    for delta in [5.0, 10.0, 10.0] {
        band.add_delta(delta, 0.0);
    }
    assert_eq!(band.position(), -1.0);
    band.add_delta(-30.0, 0.0);
    assert_eq!(band.position(), 0.0);
    assert_near(band.overflow(), -5.0, 1e-9);
    band.add_delta(-30.0, 0.0);
    assert_eq!((band.position(), band.overflow()), (35.0, 0.0));
    assert!(!band.is_stretched());
}

#[test]
fn synchronize_sets_the_position_first_and_skips_an_empty_delta() {
    let mut band = band(1590.0);
    band.add_delta(-30.0, -3600.0);
    assert_eq!(band.overflow(), -20.0);
    assert!(!band.synchronize(500.0, band.geometry, [0.0, 0.0], 0.0));
    assert_eq!((band.position(), band.filtered_delta(), band.filtered_velocity()), (500.0, 0.0, 0.0));
    assert_eq!(band.overflow(), -20.0);
    assert!(band.synchronize(500.0, band.geometry, [0.0, 10.0], 1200.0));
    assert_eq!((band.position(), band.filtered_delta(), band.filtered_velocity()), (510.0, 10.0, -1200.0));
    assert_eq!(band.overflow(), 0.0);
}

#[test]
fn a_reset_clears_the_remainder_and_a_new_position_keeps_it() {
    let mut band = band(0.0);
    band.add_delta(30.0, 0.0);
    let carried = band.overflow();
    assert_ne!(carried, 0.0);
    band.set_position(100.0);
    assert_eq!(band.overflow(), carried);
    band.reset();
    assert_eq!(band.overflow(), 0.0);
}

#[test]
fn the_stretch_has_the_sign_of_its_edge() {
    let geometry = BandGeometry::new(2000.0, 400.0);
    assert_eq!([800.0, -7.0, 1612.0, 1600.0].map(|position| geometry.stretch(position)), [0.0, -7.0, 12.0, 0.0]);
}

#[test]
fn an_edge_gives_like_the_rubber_band_of_the_mac() {
    let mut band = RubberBand::new(BandGeometry::between(0.0, 1000.0, 400.0), 0.0);
    band.points_per_pixel = 1.0;
    for _ in 0..30 {
        band.add_delta(20.0, 0.0);
    }
    assert_eq!(band.position(), -40.0);
}
