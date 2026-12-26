use loom_runtime::layout::text::*;

#[test]
fn reference_font_aligns_cap_centres_with_native_rounding() {
    let skin = BaselineFont {
        name: "Skin",
        monospaced: false,
        line_height: 15.0,
        cap_height: 9.0,
    };
    let reference = BaselineFont {
        name: "Reference",
        line_height: 20.0,
        cap_height: 14.0,
        ..skin
    };
    assert_eq!(skin.first(None), 13.0);
    assert_eq!(skin.lift(15.0, 1.0, None), 0.0);
    assert_eq!(skin.lift(15.0, 1.0, Some(reference)), -2.0);
    assert_eq!(skin.lift(15.0, 3.0, Some(reference)), 0.0);
    assert_eq!(
        skin.lift(
            15.0,
            1.0,
            Some(BaselineFont {
                cap_height: 8.0,
                ..reference
            })
        ),
        1.0
    );
    for font in [
        BaselineFont {
            name: ".HostSystem",
            ..skin
        },
        BaselineFont {
            monospaced: true,
            ..skin
        },
        BaselineFont {
            cap_height: 0.0,
            ..skin
        },
    ] {
        assert_eq!(font.lift(15.0, 1.0, Some(reference)), 0.0);
    }
}

fn line(width: f64) -> MeasuredLine {
    MeasuredLine {
        width,
        right_to_left: false,
    }
}

#[test]
fn line_grid_and_measured_size() {
    let grid = LineGrid::new(15.0, 1.0, 0.0);
    let lines = [line(30.0), line(70.0)];
    let flow = TextFlow::measure(
        &lines,
        grid,
        75.0,
        FirstLineIndent::new(20.0, 75.0, false),
        true,
    );
    assert_eq!(flow.size(), (70.0, 32.0));
    let origins: Vec<_> = flow
        .place(TextAlignment::Start, false)
        .map(|p| (p.x, p.baseline))
        .collect();
    assert_eq!(origins, [(20.0, 13.0), (0.0, 29.0)]);
    assert_eq!(LineGrid::fixed_height(12.0, 3.0, 20.0).baseline(0), 14.5);
    assert_eq!(
        TextFlow::measure(&[], grid, 45.0, FirstLineIndent::default(), true).size(),
        (0.0, 16.0)
    );
}

#[test]
fn right_indent_mirrors_the_lines() {
    let lines = [line(70.0), line(50.0), line(40.0)];
    let grid = LineGrid::new(15.0, 1.0, 0.0);
    let left = TextFlow::measure(
        &lines,
        grid,
        95.0,
        FirstLineIndent::new(20.0, 95.0, false),
        true,
    );
    let right = TextFlow::measure(
        &lines,
        grid,
        95.0,
        FirstLineIndent::new(20.0, 95.0, true),
        true,
    );
    assert_eq!(right.size(), left.size());
    for (a, b) in [
        (TextAlignment::Start, TextAlignment::End),
        (TextAlignment::Centre, TextAlignment::Centre),
        (TextAlignment::End, TextAlignment::Start),
    ] {
        for (i, (left_line, right_line)) in
            left.place(a, false).zip(right.place(b, false)).enumerate()
        {
            assert_eq!(right_line.x, left.size().0 - left_line.x - lines[i].width);
        }
    }
    assert_eq!(FirstLineIndent::new(60.0, 24.0, false).width(), 23.0);
    assert_eq!(FirstLineIndent::new(60.0, 0.0, true).width(), 0.0);
}

#[test]
fn retained_bidirectional_lines_follow_natural_alignment() {
    let lines = [
        MeasuredLine {
            right_to_left: true,
            width: 20.0,
        },
        line(50.0),
    ];
    let flow = TextFlow::measure(
        &lines,
        LineGrid::new(15.0, 1.0, 0.0),
        75.0,
        FirstLineIndent::default(),
        false,
    );
    let positions: Vec<_> = flow
        .place(TextAlignment::Start, true)
        .map(|p| (p.x, p.baseline))
        .collect();
    assert_eq!(positions, [(30.0, 13.0), (0.0, 29.0)]);
}
