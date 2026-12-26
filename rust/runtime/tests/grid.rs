use loom_runtime::layout::grid::{GridGeometry, GridRows, GridSections, GridStyle};
use loom_runtime::model::Frame;

fn style(columns: i64) -> GridStyle {
    GridStyle {
        columns,
        row_spacing: Some(12.0),
        ..GridStyle::default()
    }
}

#[test]
fn fixed_and_adaptive_columns() {
    let g = GridGeometry::resolve(style(4), 320.0);
    assert_eq!(g.columns(), 4);
    assert_eq!(g.cell_width, 74.0);
    for (minimum, spacing, count) in [
        (100.0, 8.0, 3),
        (400.0, 8.0, 1),
        (1e-30, 0.0, 64),
        (20.0, -20.0, 1),
    ] {
        let g = GridGeometry::resolve(
            GridStyle {
                minimum_cell_width: minimum,
                spacing: Some(spacing),
                ..style(4)
            },
            320.0,
        );
        assert_eq!(g.columns(), count);
    }
    assert_eq!(GridGeometry::resolve(style(3), f64::INFINITY).width, 256.0);
    let g = GridGeometry::resolve(
        GridStyle {
            width: Some(240.0),
            horizontal_padding: 16.0,
            ..style(3)
        },
        500.0,
    );
    assert_eq!(g.width, 224.0);
}

#[test]
fn out_of_order_and_consecutive_sections() {
    for headers in [&[][..], &[0], &[3, 4, 10, 23], &[0, 1, 2, 20, 21, 22]] {
        let sections = GridSections::new(headers, 29).unwrap();
        for i in (0..29)
            .chain([2, 21, 4, 4, 0, 23, 3, 27])
            .chain((0..29).rev())
        {
            let start = headers.iter().rfind(|&&h| h < i).map_or(0, |&h| h + 1);
            let column = (!headers.contains(&i)).then(|| (i - start) % 4);
            assert_eq!(
                sections.column(GridGeometry::resolve(style(4), 320.0), i),
                column
            );
        }
    }
}

#[test]
fn reflow_takes_the_tallest_cell_and_resumes_at_a_band_boundary() {
    let g = GridGeometry::resolve(style(4), 320.0);
    let heights = [10.0, 22.5, 24.0, 24.0, 50.0, 70.0, 50.0, 50.0, 12.0, 24.0];
    let sections = GridSections::new(&[2, 3, 9], heights.len()).unwrap();
    let rows = GridRows::new(g, sections, &heights, 0.0, 0.0).unwrap();
    let mut offsets = [0.0; 10];
    for from in 0..heights.len() {
        offsets[from..].fill(f64::NAN);
        assert_eq!(rows.reflow(&mut offsets, from), Some(236.5));
        assert_eq!(
            offsets,
            [
                0.0, 0.0, 34.5, 70.5, 106.5, 106.5, 106.5, 106.5, 188.5, 212.5
            ]
        );
    }
    assert_eq!(
        rows.frame(&offsets, 5),
        Some(Frame {
            x: 82.0,
            y: 106.5,
            width: 74.0,
            height: 70.0
        })
    );
    assert_eq!(
        rows.frame(&offsets, 3),
        Some(Frame {
            x: 0.0,
            y: 70.5,
            width: 320.0,
            height: 24.0
        })
    );
}

#[test]
fn hit_testing_short_rows_and_collapsed_columns() {
    let g = GridGeometry::resolve(style(4), 320.0);
    let sections = GridSections::new(&[3], 4).unwrap();
    for (x, y, i) in [
        (90.0, -1.0, 1),
        (319.0, -10.0, 2),
        (319.0, 0.0, 2),
        (319.0, 90.0, 3),
    ] {
        assert_eq!(sections.hit(g, &[0.0, 0.0, 0.0, 62.0], x, y), Some(i));
    }
    let sections = GridSections::new(&[], 6).unwrap();
    let offsets = [0.0, 0.0, 0.0, 0.0, 62.0, 62.0];
    for (width, x, y, i) in [
        (0.0, 0.0, 65.0, 4),
        (320.0, f64::NAN, 65.0, 4),
        (320.0, f64::MAX, 65.0, 5),
        (320.0, -f64::MAX, 0.0, 0),
        (320.0, 160.0, 0.0, 2),
    ] {
        let g = GridGeometry::resolve(
            GridStyle {
                spacing: Some(0.0),
                ..style(4)
            },
            width,
        );
        assert_eq!(sections.hit(g, &offsets, x, y), Some(i));
    }
    assert_eq!(sections.hit(g, &offsets[..2], 0.0, 0.0), None);
}

#[test]
fn uniform_offsets_and_unmeasured_headers() {
    let g = GridGeometry::resolve(
        GridStyle {
            columns: 2,
            cell_height: 60.0,
            spacing: Some(4.0),
            ..Default::default()
        },
        320.0,
    );
    let sections = GridSections::new(&[2], 7).unwrap();
    for (header, expected, total) in [
        (0.0, [0.0, 0.0, 64.0, 128.0, 128.0, 192.0, 192.0], 252.0),
        (44.0, [0.0, 0.0, 64.0, 112.0, 112.0, 176.0, 176.0], 236.0),
    ] {
        let heights = [0.0, 0.0, header, 0.0, 0.0, 0.0, 0.0];
        let rows = GridRows::new(g, sections, &heights, 44.0, 0.0).unwrap();
        let mut offsets = [0.0; 7];
        assert_eq!(rows.reflow(&mut offsets, 0), Some(total));
        assert_eq!(offsets, expected);
    }

    let heights = [999.0; 3001];
    let g = GridGeometry::resolve(
        GridStyle {
            columns: 3,
            cell_height: 40.0,
            spacing: Some(4.0),
            ..Default::default()
        },
        320.0,
    );
    let rows = GridRows::new(
        g,
        GridSections::new(&[], heights.len()).unwrap(),
        &heights,
        0.0,
        0.0,
    )
    .unwrap();
    let mut offsets = [0.0; 3001];
    assert_eq!(rows.reflow(&mut offsets, 0), Some(1001.0 * 44.0 - 4.0));
    for (i, value) in offsets.iter().enumerate() {
        assert_eq!(*value, (i / 3) as f64 * 44.0)
    }
}

#[test]
fn measured_zero_and_invalid_row_tables() {
    let g = GridGeometry::resolve(style(1), 120.0);
    let sections = GridSections::new(&[1], 3).unwrap();
    let rows = GridRows::new(g, sections, &[-0.0, 0.0, 0.0], 44.0, 24.0).unwrap();
    let mut offsets = [0.0; 3];
    assert_eq!(rows.reflow(&mut offsets, 0), Some(92.0));
    assert_eq!(offsets, [0.0, 12.0, 48.0]);
    assert_eq!(
        rows.frame(&offsets, 0).unwrap().height.to_bits(),
        (-0.0f64).to_bits()
    );
    assert_eq!(rows.frame(&offsets, 1).unwrap().height, 24.0);
    assert!(GridSections::new(&[2, 1], 3).is_none());
    assert!(GridSections::new(&[1, 1], 3).is_none());
    assert!(GridSections::new(&[3], 3).is_none());
    assert!(GridRows::new(g, sections, &[], 0.0, 0.0).is_none());
    assert!(rows.reflow(&mut offsets[..2], 0).is_none());
}
