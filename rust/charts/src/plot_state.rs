use crate::data::ChartData;
use crate::number::to_int;
use crate::plot::{PlotInput, Rect, Size};
use crate::tooltip::Tooltip;
use crate::types::{ChartKind, ChartOptions, Error, Span, VisualStyle};

#[derive(Clone, Debug, PartialEq)]
pub struct TooltipKey<Space> {
    pub index: usize,
    pub pie_sum: f64,
    pub kind: ChartKind,
    pub zoomed: bool,
    pub options: ChartOptions,
    pub visible: Vec<bool>,
    pub theme: i64,
    pub scale: f64,
    pub space: Space,
}

impl<Space: PartialEq + Clone> TooltipKey<Space> {
    pub fn update<Image>(
        &self,
        previous: &mut Option<Self>,
        data: &ChartData,
        draw: impl FnOnce(&Tooltip, f64, &Space) -> Option<Image>,
        present: impl FnOnce(Option<Image>),
    ) {
        if previous.as_ref() == Some(self) {
            return;
        }
        let tooltip = if self.kind == ChartKind::Pie {
            Tooltip::pie(data, &self.options, self.zoomed, self.index, self.pie_sum)
        } else {
            Tooltip::new(data, self.kind, &self.options, &self.visible, self.zoomed, self.index)
        };
        let image = tooltip.as_ref().and_then(|tooltip| draw(tooltip, self.scale, &self.space));
        *previous = (tooltip.is_none() || image.is_some()).then(|| self.clone());
        present(image);
    }
}

pub fn quantized_stamp(values: &[f64]) -> Result<u64, Error> {
    values.iter().try_fold(0xcbf2_9ce4_8422_2325, |hash: u64, value| {
        Ok((hash ^ to_int((value * 1000.0).round())? as u64).wrapping_mul(0x100_0000_01b3))
    })
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PlotKey {
    size: Size,
    scale: f64,
    kind: ChartKind,
    dual_axis: bool,
    style: VisualStyle,
    range: Span,
    left: Span,
    right: Span,
    weights: u64,
    pie_pop: u64,
    hovered_bar: Option<usize>,
    theme: i64,
    points: usize,
    series: usize,
}

impl PlotKey {
    pub fn new(
        input: &PlotInput,
        dual_axis: bool,
        style: VisualStyle,
        pie_pop: u64,
        theme: i64,
    ) -> Result<Self, Error> {
        let thousandths = |span: Span| Span::new((span.lower * 1000.0).round(), (span.upper * 1000.0).round());
        Ok(Self {
            size: input.size,
            scale: input.scale,
            kind: input.kind,
            dual_axis,
            style,
            range: input.range,
            left: thousandths(input.left),
            right: thousandths(input.right.unwrap_or(Span::new(0.0, 0.0))),
            weights: quantized_stamp(input.weights)?,
            pie_pop,
            hovered_bar: input.hovered.filter(|_| input.kind.is_bar()),
            theme,
            points: input.data.len(),
            series: input.data.series().len(),
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StrokeStyle {
    Rounded,
    Step,
}

#[derive(Clone, Copy, Debug)]
pub struct PlotPlan<'a> {
    pub drawing: PlotInput<'a>,
}

impl<'a> PlotPlan<'a> {
    pub const STROKE_WIDTH: f64 = 2.0;
    pub const FILL_ALPHA: f64 = 0.28;

    pub fn new(input: PlotInput<'a>) -> Self {
        let hovered = input.hovered.filter(|_| input.kind.is_bar());
        Self { drawing: PlotInput { hovered, ..input } }
    }

    pub fn frame(&self) -> Rect {
        Rect { x: 0.0, y: 0.0, width: self.drawing.size.width, height: self.drawing.size.height }
    }

    pub fn has_area(&self) -> bool {
        self.drawing.kind == ChartKind::Area
    }

    pub fn has_highlight(&self) -> bool {
        self.drawing.hovered.is_some()
    }

    pub fn stroke_style(&self) -> StrokeStyle {
        if self.drawing.kind == ChartKind::Step { StrokeStyle::Step } else { StrokeStyle::Rounded }
    }

    pub fn series_opacity(&self, series: usize) -> Option<f32> {
        let weight = *self.drawing.weights.get(series)?;
        Some(if self.has_highlight() {
            0.5
        } else if self.drawing.kind.starts_at_zero() {
            1.0
        } else {
            weight as f32
        })
    }

    pub fn area_opacity(&self, series: usize) -> Option<f32> {
        let weight = *self.drawing.weights.get(series)?;
        Some(if self.has_area() { weight as f32 } else { 0.0 })
    }

    pub fn visible_areas(&self, paths: usize) -> usize {
        if self.has_area() { paths } else { 0 }
    }

    pub fn visible_highlights(&self, paths: usize) -> usize {
        if self.has_highlight() { paths } else { 0 }
    }
}

#[derive(Clone, Debug)]
pub struct PlotState<Request, Viewport> {
    epoch: u64,
    rendering: Option<u64>,
    pending: Option<Request>,
    presented: Option<Viewport>,
}

impl<Request, Viewport> Default for PlotState<Request, Viewport> {
    fn default() -> Self {
        Self { epoch: 0, rendering: None, pending: None, presented: None }
    }
}

impl<Request, Viewport> PlotState<Request, Viewport> {
    pub fn epoch(&self) -> u64 {
        self.epoch
    }

    pub fn pending(&self) -> Option<&Request> {
        self.pending.as_ref()
    }

    pub fn presented(&self) -> Option<&Viewport> {
        self.presented.as_ref()
    }

    pub fn is_rendering(&self) -> bool {
        self.rendering.is_some()
    }

    pub fn is_rendering_current_epoch(&self) -> bool {
        self.rendering == Some(self.epoch)
    }

    pub fn invalidate(&mut self) {
        self.epoch = self.epoch.wrapping_add(1);
        self.pending = None;
        self.presented = None;
    }

    pub fn queue(&mut self, request: Request) {
        self.pending = Some(request);
    }

    pub fn begin_render(&mut self) -> Option<(u64, Request)> {
        if self.is_rendering() {
            return None;
        }
        let request = self.pending.take()?;
        self.rendering = Some(self.epoch);
        Some((self.epoch, request))
    }

    pub fn finish_render(&mut self, epoch: u64) -> bool {
        if self.rendering != Some(epoch) {
            return false;
        }
        self.rendering = None;
        epoch == self.epoch
    }

    pub fn mark_presented(&mut self, viewport: Viewport) {
        self.presented = Some(viewport);
    }
}
