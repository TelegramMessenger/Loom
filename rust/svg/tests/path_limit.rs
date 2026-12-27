use loom_svg::{Limits, compile};

#[test]
fn segments_without_their_letter_stop_at_the_point_limit_like_lettered_ones() {
    let picture = |d: &str, max_points: usize| {
        let source = format!(r##"<svg viewBox="0 0 9 9"><path d="{d}"/></svg>"##);
        let limits = Limits {
            max_points,
            ..Limits::APP
        };
        match compile(&source, &limits) {
            Ok(done) => format!("{:?} {:?}", done.vector, done.warnings),
            Err(error) => format!("{error:?}"),
        }
    };
    for max_points in 0..24 {
        for (run, lettered) in [
            ("M0 0 L1 1 2 2 3 3 4 4", "M0 0 L1 1 L2 2 L3 3 L4 4"),
            ("M0 0 H1 2 3 4 5 6", "M0 0 H1 H2 H3 H4 H5 H6"),
            (
                "M0 0 C1 1 2 2 3 3 4 4 5 5 6 6",
                "M0 0 C1 1 2 2 3 3 C4 4 5 5 6 6",
            ),
            ("M0 0 Q1 1 2 2 3 3 4 4", "M0 0 Q1 1 2 2 Q3 3 4 4"),
        ] {
            assert_eq!(
                picture(run, max_points),
                picture(lettered, max_points),
                "{max_points} {run}"
            );
        }
    }
}
