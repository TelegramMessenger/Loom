use loom_runtime::layout::box_model::*;
use loom_runtime::layout::containers::*;
use loom_runtime::layout::grid::GridStyle;
use loom_runtime::model::Frame;

fn size(width: f64, height: f64) -> Size {
    Size { width, height }
}
fn frame(x: f64, y: f64, width: f64, height: f64) -> Frame {
    Frame {
        x,
        y,
        width,
        height,
    }
}
fn dim(length: Length) -> Dimension {
    Dimension {
        length,
        ..Default::default()
    }
}
fn rect(width: Length, height: Length) -> BoxStyle {
    BoxStyle {
        width: dim(width),
        height: dim(height),
        ..Default::default()
    }
}

#[test]
fn percent_aspect_overlay_keeps_limits_and_margins() {
    let tile = BoxStyle {
        width: Dimension {
            length: Length::from_text("100%"),
            min: Some(100.0),
            max: Some(120.0),
        },
        height: Dimension {
            length: Length::Content,
            min: Some(52.0),
            max: Some(56.0),
        },
        aspect: Some(2.0),
        padding: Insets::all(3.0),
        margin: Insets::all(2.0),
    };
    for (width, expected) in [
        (91.75, size(104.0, 56.0)),
        (109.75, size(113.0, 58.5)),
        (151.25, size(124.0, 60.0)),
    ] {
        assert_eq!(
            tile.measure(size(width, f64::INFINITY), true)
                .finish(Size::default(), false),
            expected
        );
    }
    assert_eq!(
        tile.place(frame(0.0, 0.0, 109.75, 58.5), None),
        frame(2.0, 2.0, 105.75, 54.5)
    );
}

#[test]
fn negative_margins_and_oversized_margins() {
    for (left, top, expected) in [
        (-5.0, 0.0, frame(-2.0, 4.0, 17.0, 8.0)),
        (0.0, -6.0, frame(3.0, -2.0, 12.0, 14.0)),
        (13.0, 9.0, frame(16.0, 13.0, 0.0, 0.0)),
    ] {
        let s = BoxStyle {
            margin: Insets {
                leading: left,
                top,
                ..Default::default()
            },
            ..Default::default()
        };
        assert_eq!(s.place(frame(3.0, 4.0, 12.0, 8.0), None), expected);
    }
}

#[test]
fn remeasure_filling_child_when_margins_require_a_new_row() {
    let mut field = rect(Length::Content, Length::Points(30.0));
    field.width.max = Some(f64::INFINITY);
    field.width.min = Some(70.0);
    field.margin = Insets {
        leading: 8.0,
        trailing: 8.0,
        ..Default::default()
    };
    let children = [rect(Length::Points(120.0), Length::Points(20.0)), field];
    let mut frames = Vec::new();
    let mut offers = Vec::new();
    let result = wrap(
        200.0,
        4.0,
        (0.0, 0.0),
        &children,
        |i, offer| {
            offers.push((i, offer.width));
            let measure = children[i].measure(offer, true);
            Ok::<_, ()>(measure.finish(Size::default(), false))
        },
        |i, f| {
            frames.push(children[i].place(f, None));
            Ok(())
        },
    )
    .unwrap();
    assert_eq!(offers, [(0, 200.0), (1, 76.0), (1, 200.0)]);
    assert_eq!(frames[1], frame(8.0, 24.0, 184.0, 30.0));
    assert_eq!(result, size(200.0, 54.0));
}

#[test]
fn wrap_fills_remaining_width_and_keeps_fractional_spacing() {
    for (minimum, x, y, width) in [
        (Some(50.0), 128.0, 0.0, 72.0),
        (Some(80.0), 0.0, 24.0, 200.0),
        (None, 0.0, 24.0, 200.0),
    ] {
        let mut field = rect(Length::Content, Length::Points(30.0));
        field.width.max = Some(f64::INFINITY);
        field.width.min = minimum;
        let tile = rect(Length::Points(60.0), Length::Points(20.0));
        let children = [tile, tile, field];
        let mut frames = Vec::new();
        wrap(
            200.0,
            4.0,
            (0.0, 0.0),
            &children,
            |i, offer| {
                Ok::<_, ()>(
                    children[i]
                        .measure(offer, true)
                        .finish(Size::default(), false),
                )
            },
            |_, f| {
                frames.push(f);
                Ok(())
            },
        )
        .unwrap();
        assert_eq!(frames[2], frame(x, y, width, 30.0));
    }
    let mut frames = Vec::new();
    let result = wrap(
        84.4,
        4.4,
        (0.0, 0.0),
        &[BoxStyle::default(); 2],
        |_, _| Ok::<_, ()>(size(40.0, 20.0)),
        |_, f| {
            frames.push(f);
            Ok(())
        },
    )
    .unwrap();
    assert_eq!(frames[1], frame(44.4, 0.0, 40.0, 20.0));
    assert_eq!(result.height, 20.0);
}

#[test]
fn grid_cells_keep_explicit_sizes_and_fill_their_band() {
    use Length::*;
    let mut tall = rect(Content, Points(60.0));
    tall.margin = Insets {
        leading: 5.0,
        trailing: 5.0,
        ..Default::default()
    };
    let children = [
        rect(Points(28.0), Points(28.0)),
        rect(Content, Points(20.0)),
        rect(Fraction(0.5), Points(40.0)),
        tall,
        rect(Content, Content),
        rect(Points(150.0), Points(30.0)),
        rect(Fraction(1.0), Fill),
        rect(Points(20.0), Points(24.0)),
    ];
    let mut frames = Vec::new();
    let g = GridStyle {
        columns: 2,
        spacing: Some(10.0),
        ..Default::default()
    };
    let result = grid(
        GridKind::Grid,
        g,
        210.0,
        (0.0, 0.0),
        &children,
        |i, offer| {
            let measurement = children[i].measure(offer, true);
            Ok::<_, ()>(measurement.finish(
                if i == 4 {
                    size(30.0, 16.0)
                } else {
                    Size::default()
                },
                false,
            ))
        },
        |i, f| {
            frames.push(children[i].place(f, None));
            Ok(())
        },
    )
    .unwrap();
    assert_eq!(result, size(210.0, 172.0));
    assert_eq!(
        frames,
        [
            frame(0.0, 0.0, 28.0, 28.0),
            frame(110.0, 0.0, 100.0, 20.0),
            frame(0.0, 38.0, 50.0, 40.0),
            frame(115.0, 38.0, 90.0, 60.0),
            frame(0.0, 108.0, 100.0, 30.0),
            frame(110.0, 108.0, 100.0, 30.0),
            frame(0.0, 148.0, 100.0, 24.0),
            frame(110.0, 148.0, 20.0, 24.0)
        ]
    );
}
