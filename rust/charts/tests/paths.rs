use loom_charts::{
    ChartData, ChartKind, Error, PlotInput, PlotLayout, Series, Shape, Size, Span, decimate_stacked, sample_runs,
    y_range, zoom_window,
};
use std::iter::once;

fn data(rows: &[&[f64]]) -> ChartData {
    let x = (0..rows[0].len()).map(|index| index as f64).collect();
    ChartData::new(x, rows.iter().map(|row| Series::new("", row.to_vec())).collect())
}

fn numbers(kind: ChartKind, rows: &[&[f64]], weights: &[f64], width: f64) -> Result<Vec<(usize, Vec<f64>)>, Error> {
    let input = PlotInput {
        data: &data(rows),
        kind,
        size: Size { width, height: 100.0 },
        scale: 1.0,
        range: Span::new(0.0, 1.0),
        left: Span::new(0.0, 10.0),
        right: None,
        weights,
        hovered: None,
        preview: true,
    };
    let mut paths = Vec::new();
    PlotLayout::default().paths(&input, |path| {
        paths.push((
            path.series,
            match path.shape {
                Shape::Line { points, .. } | Shape::Band { points } => points.iter().map(|point| point.y).collect(),
                Shape::Bars { rects, .. } => {
                    rects.iter().flat_map(|rect| [rect.x, rect.y, rect.width, rect.height]).collect()
                }
            },
        ));
    })?;
    Ok(paths)
}

#[test]
fn a_short_series_ends_at_its_last_value() {
    let long: Vec<f64> = (0..8).map(f64::from).collect();
    for width in [60.0, 4.0] {
        let paths = numbers(ChartKind::Line, &[&long, &[9.0, 7.0, 5.0]], &[1.0, 1.0], width).expect("paths");
        assert_eq!(paths[1], (1, vec![10.0, 30.0, 50.0]));
    }
    assert_eq!(numbers(ChartKind::StackedArea, &[&long, &[9.0]], &[1.0, 1.0], 60.0), Err(Error::ShortSeries));
    assert_eq!(numbers(ChartKind::Line, &[&long, &long], &[1.0], 60.0), Err(Error::MissingWeight));
}

#[test]
fn a_band_above_a_fading_series_starts_on_that_series() {
    let rows: [&[f64]; 4] = [&[1.0, 2.0, 3.0], &[500.0, 250.0, 0.0], &[2.0, 3.0, 4.0], &[1.0, 1.0, 1.0]];
    let paths = numbers(ChartKind::StackedArea, &rows, &[1.0, 0.004, 0.5, 1.0], 60.0).expect("paths");
    assert_eq!(
        paths,
        [
            (0, vec![90.0, 80.0, 70.0, 100.0, 100.0, 100.0]),
            (2, vec![60.0, 55.0, 50.0, 70.0, 70.0, 70.0]),
            (3, vec![50.0, 45.0, 40.0, 50.0, 55.0, 60.0]),
        ]
    );
}

#[test]
fn grouped_bars_stand_side_by_side_and_empty_ones_are_left_out() {
    let rows: [&[f64]; 3] = [&[2.0, 0.0, 4.0], &[6.0, -3.0, 8.0], &[5.0, 5.0, 10.0]];
    let paths = numbers(ChartKind::Bars, &rows, &[1.0, 0.0, 0.5], 60.0).expect("paths");
    assert_eq!(
        paths,
        [
            (0, vec![1.0, 80.0, 8.5, 20.0, 41.0, 60.0, 8.5, 40.0]),
            (2, vec![10.5, 75.0, 8.5, 25.0, 30.5, 75.0, 8.5, 25.0, 50.5, 50.0, 8.5, 50.0]),
        ]
    );
}

#[test]
fn percent_keeps_the_widest_change_of_an_inner_edge() {
    let (mut a, mut b, mut c) = (vec![4.0; 401], vec![3.0; 401], vec![5.0; 401]);
    (b[9], c[9], b[13], c[13]) = (8.0, 0.0, 0.0, 8.0);
    (a[17], b[17], c[17]) = (400.0, 300.0, 500.0);
    let bands = decimate_stacked(&data(&[&a, &b, &c]), &[0.5], 0..401, 17, true).expect("bands");
    assert_eq!(bands.xs.iter().filter(|x| **x == 9.0 || **x == 13.0).count(), 2);
    let middle = bands.bands().nth(1).expect("band");
    assert_eq!(
        (middle.iter().copied().fold(0.0, f64::max), middle.iter().copied().fold(100.0, f64::min)),
        (100.0, 20.0)
    );
}

#[test]
fn many_series_have_the_same_scale_as_a_plain_sum() {
    let rows: Vec<Vec<f64>> = (0..40)
        .map(|series| (0..1500).map(|index| f64::from((index * 37 + series * 101) % 53 - 6)).collect())
        .collect();
    let rows: Vec<&[f64]> = rows.iter().map(Vec::as_slice).collect();
    let sum = |index: usize| rows.iter().map(|row| row[index].max(0.0)).sum::<f64>();
    for window in [0..1500, 7..1400, 64..700] {
        let highest = window.clone().map(sum).fold(0.0, f64::max);
        let range = y_range(&data(&rows), ChartKind::StackedArea, &[], Some(&[1.0; 40]), window, false);
        assert_eq!(range, Ok((Span::new(0.0, highest), None)));
    }
}

#[test]
fn blocks_answer_as_a_plain_scan_at_every_length() {
    for length in [0, 1, 63, 64, 65, 255, 4_095, 4_096, 4_097, 8_191, 8_192, 8_193, 12_300] {
        let row = |seed: u32| -> Vec<f64> {
            let value = |index: u32| match (index * 7_919 + seed) % 1_009 {
                0 => f64::NAN,
                value => f64::from(value) - 400.5,
            };
            (0..length).map(value).collect()
        };
        let (values, other) = (row(1), row(500));
        let (series, length) = (Series::new("", values.clone()), values.len());
        let chart = data(&[&values, &other]);
        for start in [0, 1, 64, 4_000, 4_096, 4_100, 8_192] {
            for end in [1, 64, 130, 4_096, 4_200, 8_192, 8_300, length].map(|end| end.min(length)) {
                let part = values.get(start..end).unwrap_or(&[]);
                let low = part.iter().copied().fold(f64::INFINITY, f64::min);
                let high = part.iter().copied().fold(f64::NEG_INFINITY, f64::max);
                assert_eq!(
                    series.min_max(start..end),
                    (low <= high).then_some((low, high)),
                    "{start}..{end} of {length}"
                );
                if part.is_empty() {
                    continue;
                }
                let sample = |series: Option<&Series>, values: &[f64]| {
                    let mut room = [0; 6];
                    let count = sample_runs(series, values, once(start..end), true, &mut room);
                    (count, room)
                };
                assert_eq!(sample(Some(&series), &[]), sample(None, &values), "{start}..{end} of {length}");
                let sum = |index: usize| values[index].max(0.0) + other[index].max(0.0);
                let highest = (start..end).map(sum).fold(0.0, f64::max);
                let limits = y_range(&chart, ChartKind::StackedArea, &[], Some(&[1.0; 2]), start..end, false);
                let top = if highest > 0.0 { highest } else { 1.0 };
                assert_eq!(limits, Ok((Span::new(0.0, top), None)), "{start}..{end} of {length}");
            }
        }
    }
}

#[test]
fn the_lowest_and_highest_values_are_found_in_later_groups() {
    let mut values = vec![1.0; 8_193];
    (values[4_096], values[8_192]) = (-5.0, 9.0);
    let series = Series::new("", values.clone());
    assert_eq!(series.min_max(0..8_193), Some((-5.0, 9.0)));
    assert_eq!(series.min_max(0..8_192), Some((-5.0, 1.0)));
    assert_eq!(series.min_max(4_097..8_193), Some((1.0, 9.0)));
    let limits = y_range(&data(&[&values]), ChartKind::Line, &[], Some(&[1.0]), 0..8_193, false);
    assert_eq!(limits, Ok((Span::new(-5.0, 9.0), None)));
}

#[test]
fn an_index_that_stops_swift_is_an_error() {
    assert_eq!(zoom_window(29, 30), Ok(23..30));
    assert_eq!(zoom_window(i64::MIN, 30), Err(Error::OutOfRange));
}
