use loom_charts::{
    ChartData, ChartKind, ChartOptions, PlotInput, PlotKey, PlotPlan, PlotState, Rect, Series, Size, Span, StrokeStyle,
    TooltipKey, VisualStyle, quantized_stamp,
};

fn data() -> ChartData {
    let rows = [("a", vec![0.0, 25.0, 50.0]), ("b", vec![10.0, 20.0, 30.0]), ("c", vec![100.0, 75.0, 50.0])];
    ChartData::new(vec![0.0, 10.0, 20.0], rows.map(|(name, values)| Series::new(name, values)).into())
}

fn input<'a>(data: &'a ChartData, kind: ChartKind, weights: &'a [f64], hovered: Option<usize>) -> PlotInput<'a> {
    PlotInput {
        data,
        kind,
        size: Size { width: 240.0, height: 120.0 },
        scale: 2.0,
        range: Span::new(0.0, 1.0),
        left: Span::new(0.0, 100.0004),
        right: None,
        weights,
        hovered,
        preview: false,
    }
}

#[test]
fn only_the_newest_request_is_drawn_and_an_old_epoch_is_dropped() {
    let mut state = PlotState::<&str, &str>::default();
    assert!(state.begin_render().is_none());
    state.queue("first");
    assert_eq!(state.begin_render(), Some((0, "first")));
    assert!(state.is_rendering_current_epoch());
    state.queue("dropped");
    state.queue("newest");
    assert_eq!(state.begin_render(), None);
    assert!(!state.finish_render(99));
    assert!(state.is_rendering());
    assert!(state.finish_render(0));
    state.mark_presented("first");
    assert_eq!(state.begin_render(), Some((0, "newest")));
    state.queue("cleared");
    state.invalidate();
    assert_eq!((state.epoch(), state.pending(), state.presented()), (1, None, None));
    assert!(state.is_rendering() && !state.is_rendering_current_epoch());
    assert!(!state.finish_render(0));
    assert!(!state.is_rendering());
    state.queue("third");
    assert_eq!(state.begin_render(), Some((1, "third")));
    assert!(state.finish_render(1));
}

#[test]
fn a_key_rounds_to_thousandths_and_knows_the_hovered_bar_only() {
    let data = data();
    let key = |kind, weights: &[f64], hovered| {
        PlotKey::new(&input(&data, kind, weights, hovered), false, VisualStyle::Glass, 0, 7).expect("key")
    };
    let line = key(ChartKind::Line, &[1.0, 0.5004, 0.0], None);
    assert_eq!(line, key(ChartKind::Line, &[1.0, 0.5001, 0.0], Some(2)));
    assert_ne!(line, key(ChartKind::Line, &[1.0, 0.5006, 0.0], None));
    assert_ne!(key(ChartKind::Bars, &[1.0], None), key(ChartKind::Bars, &[1.0], Some(2)));
    assert_ne!(quantized_stamp(&[]), quantized_stamp(&[0.0]));
    assert!(quantized_stamp(&[f64::NAN]).is_err());
}

#[test]
fn a_plan_dims_the_other_bars_and_fades_lines_by_weight() {
    let data = data();
    let plan = |kind, hovered| PlotPlan::new(input(&data, kind, &[1.0, 0.4, 0.0], hovered));
    let area = plan(ChartKind::Area, Some(2));
    assert_eq!(area.frame(), Rect { x: 0.0, y: 0.0, width: 240.0, height: 120.0 });
    assert_eq!((area.drawing.hovered, area.series_opacity(1), area.area_opacity(1)), (None, Some(0.4), Some(0.4)));
    assert_eq!((area.visible_areas(3), area.visible_highlights(3)), (3, 0));
    assert_eq!(plan(ChartKind::Step, None).stroke_style(), StrokeStyle::Step);
    let bars = plan(ChartKind::Bars, Some(1));
    assert_eq!((bars.series_opacity(0), bars.visible_highlights(2), bars.series_opacity(3)), (Some(0.5), 2, None));
    assert_eq!(plan(ChartKind::StackedBars, None).series_opacity(1), Some(1.0));
}

#[test]
fn a_tooltip_is_drawn_again_after_a_failure_and_once_for_each_key() {
    let data = data();
    let mut previous = None;
    let mut images = Vec::new();
    for (space, scale, theme, succeeds) in [
        ("sRGB", 2.0, 1, true),
        ("sRGB", 2.0, 1, true),
        ("P3", 2.0, 1, false),
        ("P3", 2.0, 1, true),
        ("P3", 2.0, 1, true),
        ("P3", 1.0, 1, true),
        ("P3", 1.0, 2, true),
    ] {
        let key = TooltipKey {
            index: 1,
            pie_sum: 0.0,
            kind: ChartKind::Line,
            zoomed: false,
            options: ChartOptions::default(),
            visible: vec![true, true, false],
            theme,
            scale,
            space,
        };
        let draw = |tooltip: &loom_charts::Tooltip, density: f64, space: &&'static str| {
            assert_eq!((tooltip.rows.len(), density), (2, scale));
            succeeds.then_some(*space)
        };
        key.update(&mut previous, &data, draw, |image| images.push(image));
        assert_eq!(previous.is_some(), succeeds);
        let hidden = TooltipKey { visible: vec![false; 3], ..key };
        let mut cleared = None;
        for _ in 0..2 {
            hidden.update(
                &mut cleared,
                &data,
                |_, _, _| -> Option<()> { panic!("nothing to draw") },
                |image| {
                    assert_eq!(image, None);
                },
            );
        }
        assert_eq!(cleared, Some(hidden));
    }
    assert_eq!(images, [Some("sRGB"), None, Some("P3"), Some("P3"), Some("P3")]);
}
