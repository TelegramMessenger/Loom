#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, find, keep};
use loom_charts::{
    ChartData, ChartKind, PlotInput, PlotLayout, Samples, Series, Shape, Size, Span,
    decimate_stacked, y_range,
};
use std::{
    mem::take,
    sync::{Mutex, PoisonError},
};

#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct LoomChartFrame {
    pub(crate) width: f64,
    pub(crate) height: f64,
    pub(crate) scale: f64,
    pub(crate) lower: f64,
    pub(crate) upper: f64,
    pub(crate) bottom: f64,
    pub(crate) top: f64,
}

fn kind(number: u32) -> Option<ChartKind> {
    use ChartKind::*;
    let kinds = [
        Line,
        Area,
        StackedArea,
        Bars,
        StackedBars,
        Percent,
        Step,
        Pie,
    ];
    kinds.get(number as usize).copied()
}

fn write(output: &mut [f64], numbers: &[f64]) -> bool {
    let is_whole = output.len() == numbers.len();
    if is_whole {
        output.copy_from_slice(numbers);
    }
    is_whole
}

pub(crate) fn series(values: Option<&[f64]>) -> LoomBridgeAnswer {
    keep(
        |_| values.map_or(0, <[f64]>::len),
        || Some(Samples::new(values?.to_vec())),
    )
}

fn kept_series(id: u64) -> Option<Series> {
    find::<Samples>(id).map(Series::from)
}

pub(crate) fn data(x: Option<&[f64]>, series: Option<&[u64]>) -> LoomBridgeAnswer {
    let kept = |&id: &u64| match id {
        0 => Some(Series::new("", Vec::new())),
        id => kept_series(id),
    };
    keep(
        |_| 0,
        || {
            Some(ChartData::new(
                x?.to_vec(),
                series?.iter().map(kept).collect::<Option<_>>()?,
            ))
        },
    )
}

#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct LoomChartRun {
    first: usize,
    end: usize,
}

pub(crate) fn runs(
    data: u64,
    x: &[f64],
    window: std::ops::Range<usize>,
    lower: f64,
    upper: f64,
    columns: usize,
    output: &mut [LoomChartRun],
) -> usize {
    let data = find::<ChartData>(data);
    let mut count = 0;
    loom_charts::column_runs(data.as_deref(), x, window, lower, upper, columns, |run| {
        if let Some(out) = output.get_mut(count) {
            *out = LoomChartRun {
                first: run.start,
                end: run.end,
            };
        }
        count += 1;
    });
    count
}

pub(crate) fn samples(
    series: u64,
    y: &[f64],
    runs: &[LoomChartRun],
    endpoints: bool,
    output: &mut [usize],
) -> usize {
    let series = kept_series(series);
    loom_charts::sample_runs(
        series.as_ref(),
        y,
        runs.iter().map(|run| run.first..run.end),
        endpoints,
        output,
    )
}

pub(crate) fn limits(
    data: u64,
    number: u32,
    first: usize,
    end: usize,
    dual_axis: bool,
    weights: &[f64],
    output: &mut [f64],
) -> bool {
    let range = || {
        let (data, kind) = (find::<ChartData>(data)?, kind(number)?);
        y_range(&data, kind, &[], Some(weights), first..end, dual_axis).ok()
    };
    range().is_some_and(|(left, right)| {
        let right = right.unwrap_or(Span::new(0.0, 0.0));
        write(output, &[left.lower, left.upper, right.lower, right.upper])
    })
}

pub(crate) fn layout() -> LoomBridgeAnswer {
    keep(|_| 0, || Some(Mutex::new(PlotLayout::default())))
}

pub(crate) fn stack(
    layout: u64,
    data: u64,
    normalized: bool,
    frame: LoomChartFrame,
    weights: &[f64],
    output: &mut [f64],
) -> bool {
    let Some((layout, data)) = find::<Mutex<PlotLayout>>(layout).zip(find::<ChartData>(data))
    else {
        return false;
    };
    let input = PlotInput {
        data: &data,
        kind: if normalized {
            ChartKind::Percent
        } else {
            ChartKind::StackedArea
        },
        size: Size {
            width: frame.width,
            height: frame.height,
        },
        scale: frame.scale,
        range: Span::new(frame.lower, frame.upper),
        left: Span::new(frame.bottom, frame.top),
        right: None,
        weights,
        hovered: None,
        preview: false,
    };
    let (mut rest, _) = output.as_chunks_mut();
    let mut is_whole = true;
    let mut layout = layout.lock().unwrap_or_else(PoisonError::into_inner);
    let drawn = layout.paths(&input, |path| {
        let Shape::Band { points } = path.shape else {
            return;
        };
        let place = take(&mut rest).split_at_mut_checked(points.len() + 1);
        let Some(([head, band @ ..], others)) = place else {
            is_whole = false;
            return;
        };
        *head = [path.series as f64, points.len() as f64];
        for (place, point) in band.iter_mut().zip(points) {
            *place = [point.x, point.y];
        }
        rest = others;
    });
    drawn.is_ok() && is_whole
}

pub(crate) fn bands(
    data: u64,
    first: usize,
    end: usize,
    buckets: usize,
    normalized: bool,
    weights: &[f64],
    output: &mut [f64],
) -> bool {
    let mut bands = || {
        let data = find::<ChartData>(data)?;
        let bands = decimate_stacked(&data, weights, first..end, buckets, normalized).ok()?;
        let (count, rows) = output.split_first_mut()?;
        let width = rows.len() / (data.series().len() + 1);
        *count = bands.xs.len() as f64;
        let sources = std::iter::once(bands.xs.as_slice()).chain(bands.bands());
        for (row, source) in rows.chunks_exact_mut(width.max(1)).zip(sources) {
            row.get_mut(..source.len())?.copy_from_slice(source);
        }
        Some(())
    };
    bands().is_some()
}

pub(crate) fn spreads(
    series: u64,
    first: usize,
    end: usize,
    size: usize,
    output: &mut [f64],
) -> bool {
    let (rows, rest) = output.as_chunks_mut();
    let Some(series) = kept_series(series).filter(|_| size > 0 && first <= end) else {
        return false;
    };
    let is_whole = rows.len() == (end - first).div_ceil(size) && rest.is_empty();
    if is_whole {
        for (row, start) in rows.iter_mut().zip((first..).step_by(size)) {
            let (low, high) = series
                .min_max(start..end.min(start.saturating_add(size)))
                .unwrap_or((f64::INFINITY, f64::NEG_INFINITY));
            *row = [low, high];
        }
    }
    is_whole
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DONE, REFUSED, free};
    use std::{sync::Arc, thread::scope};

    fn keep_data(x: &[f64], rows: &[Vec<f64>]) -> u64 {
        let ids: Vec<u64> = rows.iter().map(|row| series(Some(row)).id).collect();
        let kept = data(Some(x), Some(&ids));
        assert_eq!(kept.state, DONE);
        assert!(ids.into_iter().all(free));
        kept.id
    }

    fn noise(count: usize, series: usize) -> (Vec<f64>, Vec<Vec<f64>>) {
        let mut state = 7u64;
        let mut next = || {
            state = state
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            (state >> 58) as f64 - 9.0
        };
        let x = (0..count).map(|index| index as f64).collect();
        (
            x,
            (0..series)
                .map(|_| (0..count).map(|_| next()).collect())
                .collect(),
        )
    }

    fn crate_data(x: &[f64], series: &[Vec<f64>]) -> ChartData {
        let series = series
            .iter()
            .map(|values| Series::new("", values.clone()))
            .collect();
        ChartData::new(x.to_vec(), series)
    }

    const FRAME: LoomChartFrame = LoomChartFrame {
        width: 40.0,
        height: 100.0,
        scale: 2.0,
        lower: 0.1,
        upper: 0.9,
        bottom: 0.0,
        top: 150.0,
    };

    #[test]
    fn charts_share_a_series_and_refuse_one_that_is_gone() {
        assert_eq!(series(None).state, REFUSED);
        assert_eq!(data(None, Some(&[])).state, REFUSED);
        assert_eq!(data(Some(&[]), None).state, REFUSED);
        let row = series(Some(&[3.0, 5.0]));
        assert_eq!((row.length, row.state), (2, DONE));
        let charts = [&[row.id][..], &[0, row.id]].map(|ids| data(Some(&[1.0, 2.0]), Some(ids)).id);
        assert!(free(row.id));
        assert_eq!(data(Some(&[1.0, 2.0]), Some(&[row.id])).state, REFUSED);
        for (id, weights) in charts.into_iter().zip([&[1.0][..], &[1.0, 1.0]]) {
            let mut output = [0.0; 4];
            assert!(limits(id, 3, 0, 2, false, weights, &mut output));
            assert_eq!(output, [0.0, 5.0, 0.0, 0.0]);
            assert!(free(id));
            assert!(!limits(id, 3, 0, 2, false, weights, &mut output));
        }
    }

    #[test]
    fn a_chart_holds_the_kept_numbers_themselves() {
        let id = series(Some(&[3.0, 5.0])).id;
        let kept = find::<Samples>(id).unwrap();
        let charts = [(); 2].map(|_| data(Some(&[1.0, 2.0]), Some(&[id])).id);
        assert_eq!(Arc::strong_count(&kept), 4);
        assert!(free(id) && charts.into_iter().all(free));
        assert_eq!(Arc::strong_count(&kept), 1);
    }

    #[test]
    fn limits_have_a_second_axis_only_when_the_chart_has_one() {
        let id = keep_data(&[1.0, 2.0], &[vec![3.0, 5.0], vec![-7.0, 2.0]]);
        let ask = |kind, first, end, dual_axis| {
            let mut output = [0.0; 4];
            limits(id, kind, first, end, dual_axis, &[1.0, 1.0], &mut output).then_some(output)
        };
        assert_eq!(ask(0, 0, 2, true), Some([3.0, 5.0, -7.0, 2.0]));
        assert_eq!(ask(0, 0, 2, false), Some([-7.0, 5.0, 0.0, 0.0]));
        assert_eq!(ask(0, 2, 2, true), Some([0.0, 1.0, 0.0, 1.0]));
        assert_eq!(ask(5, 0, usize::MAX, true), Some([0.0, 100.0, 0.0, 0.0]));
        assert_eq!(ask(8, 0, 2, false), None);
        for length in [0, 3, 5] {
            assert!(!limits(
                id,
                0,
                0,
                2,
                false,
                &[1.0, 1.0],
                &mut vec![0.0; length]
            ));
        }
        assert!(free(id));
    }

    #[test]
    fn a_stack_is_the_same_as_in_the_crate_on_two_threads_at_once() {
        let (x, series) = noise(900, 3);
        let (id, data) = (keep_data(&x, &series), crate_data(&x, &series));
        let plot = layout().id;
        for (normalized, kind) in [(false, ChartKind::StackedArea), (true, ChartKind::Percent)] {
            let (weights, mut expected) = ([1.0, 0.0, 0.5], Vec::new());
            let input = PlotInput {
                data: &data,
                kind,
                size: Size {
                    width: 40.0,
                    height: 100.0,
                },
                scale: 2.0,
                range: Span::new(0.1, 0.9),
                left: Span::new(0.0, 150.0),
                right: None,
                weights: &weights,
                hovered: None,
                preview: false,
            };
            let add = |path: loom_charts::SeriesPath| {
                let Shape::Band { points } = path.shape else {
                    unreachable!()
                };
                expected.extend([path.series as f64, points.len() as f64]);
                expected.extend(points.iter().flat_map(|point| [point.x, point.y]));
            };
            PlotLayout::default().paths(&input, add).unwrap();
            let draw = |length| {
                let mut points = vec![0.0; length];
                stack(plot, id, normalized, FRAME, &weights, &mut points).then_some(points)
            };
            scope(|scope| {
                for _ in 0..2 {
                    scope.spawn(|| assert_eq!(draw(expected.len()).as_ref(), Some(&expected)));
                }
            });
            let longer = draw(expected.len() + 6).unwrap();
            assert_eq!(longer[..expected.len()], expected);
            assert_eq!(longer[expected.len()..], [0.0; 6]);
            assert_eq!(draw(expected.len() - 1), None);
            assert_eq!(draw(0), None);
        }
        let draw = |weights: &[f64]| stack(plot, id, false, FRAME, weights, &mut [0.0; 1200]);
        assert!(draw(&[1.0; 3]) && !draw(&[1.0]));
        assert!(free(id) && !draw(&[1.0; 3]));
        assert!(free(plot));
    }

    #[test]
    fn bands_stand_in_rows_of_one_width() {
        let (x, series) = noise(400, 2);
        let (id, data) = (keep_data(&x, &series), crate_data(&x, &series));
        for (end, buckets, width) in [(400, 16, 16), (10, 16, 10), (400, 17, 20)] {
            let expected = decimate_stacked(&data, &[1.0], 3..end, buckets, true).unwrap();
            let mut numbers = vec![0.0; 1 + 3 * width];
            assert!(bands(id, 3, end, buckets, true, &[1.0], &mut numbers));
            let count = numbers[0] as usize;
            let row = |index: usize| &numbers[1 + index * width..][..count];
            assert_eq!(row(0), expected.xs);
            assert_eq!([row(1), row(2)], *expected.bands().collect::<Vec<_>>());
        }
        assert!(!bands(id, 0, 400, 16, false, &[], &mut [0.0; 46]));
        assert!(!bands(id, 0, 400, 16, false, &[], &mut []));
        assert!(free(id));
    }

    #[test]
    fn spreads_cover_the_last_short_piece() {
        let id = series(Some(&[4.0, 1.0, 2.0, f64::NAN, 9.0])).id;
        let ask = |first, end, size, length| {
            let mut output = vec![0.0; length];
            spreads(id, first, end, size, &mut output).then_some(output)
        };
        assert_eq!(ask(0, 5, 2, 6), Some(vec![1.0, 4.0, 2.0, 2.0, 9.0, 9.0]));
        assert_eq!(ask(1, 5, 4, 2), Some(vec![1.0, 9.0]));
        assert_eq!(
            ask(3, 4, usize::MAX, 2),
            Some(vec![f64::INFINITY, f64::NEG_INFINITY])
        );
        assert_eq!(ask(2, 2, 1, 0), Some(vec![]));
        for (end, size, length) in [(5, 0, 4), (5, 2, 2), (5, 2, 5), (5, 2, 6), (0, 1, 0)] {
            assert_eq!(ask(1, end, size, length), None);
        }
        assert!(free(id));
        assert_eq!(ask(0, 5, 5, 2), None);
    }
}
