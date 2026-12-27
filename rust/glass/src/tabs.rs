use crate::builder::{Builder, Parts, Press as LightPress};
use crate::control_scenes;
use crate::displacement::Displacement;
use crate::plan::Plan;
use crate::program_controls::Vibrant;
use crate::rect_ops;
use crate::segmented::LensDraw;
use crate::tab_ink;
use crate::tab_lens::TabLens;
use crate::{Rect, Size, swift_min};

pub const PAD: f64 = 28.0;

#[derive(Clone, Debug)]
pub struct Tabs {
    pub tabs: TabLens,
    pub dark: bool,
    pub canvas: Size,
    pub scale: f64,
}

impl Tabs {
    pub fn plan(&self, bar: Rect, gamma: f64) -> Option<Plan> {
        let area = control_scenes::lens(
            rect_ops::union(self.tabs.rect, bar),
            self.canvas,
            self.scale,
        )?;
        let mut lens = self.tabs.scene(self.canvas, self.scale)?;
        lens.render_options.target_gamma = gamma;
        Some(Plan::new(&area, PAD)?.sharing(&lens))
    }

    fn lens_draw(&self, parts: Parts) -> LensDraw {
        LensDraw {
            rect: self.tabs.rect,
            canvas: self.canvas,
            scale: self.scale,
            progress: self.tabs.optics,
            dark: self.dark,
            draws_pill: false,
            follows_tabs: true,
            parts,
        }
    }
}

impl Builder {
    pub fn tab_highlight(&mut self, f: &Tabs, opacity: f64, gamma: f64) -> bool {
        let rect = f.tabs.rect;
        let vibrant = Vibrant {
            clamp: 0.0,
            opacity,
            shape: Some((
                rect,
                swift_min(rect_ops::width(rect), rect_ops::height(rect)) / 2.0,
            )),
            ..Vibrant::new(tab_ink::highlight(f.dark))
        };
        self.vibrant(vibrant, None, f.canvas, f.scale, gamma)
    }

    pub fn tab_backdrop(&mut self, f: &Tabs, plan: &Plan) -> bool {
        f.tabs
            .backdrop(f.canvas, f.scale)
            .is_none_or(|step| self.displacement(plan, &step, false))
    }

    pub fn tab_glass(&mut self, f: &Tabs, plan: &Plan) -> bool {
        if f.tabs.optics < 1.0
            && !self.tab_highlight(
                f,
                1.0 - f.tabs.optics,
                plan.root.render_options.target_gamma,
            )
        {
            return false;
        }
        self.lens(f.lens_draw(Parts::BODY), plan)
    }

    pub fn tab_ink(
        &mut self,
        matrix: [f64; 20],
        area: Rect,
        press: Option<&LightPress>,
        canvas: Size,
        scale: f64,
        gamma: f64,
    ) -> bool {
        let vibrant = Vibrant {
            clamp: 0.0,
            shape: Some((area, 0.0)),
            floors: true,
            ..Vibrant::new(matrix)
        };
        self.vibrant(vibrant, None, canvas, scale, gamma)
            && press.is_none_or(|press| self.light(press, canvas, scale, gamma))
    }

    pub fn tab_content(&mut self, f: &Tabs, bend: usize, plan: &Plan) -> bool {
        let steps: Vec<Displacement> = f.tabs.icons(f.canvas, f.scale);
        steps
            .get(bend)
            .is_none_or(|step| self.displacement(plan, step, true))
    }

    pub fn tab_edge(&mut self, f: &Tabs, plan: &Plan) -> bool {
        self.lens(f.lens_draw(Parts::from_raw(2 | 4)), plan)
    }
}
