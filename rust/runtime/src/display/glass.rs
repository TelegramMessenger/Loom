use super::{Rgba, Theme};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct GlassTints {
    pub system: Option<Rgba>,
    pub light: Option<Rgba>,
    pub dark: Option<Rgba>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct GlassStyle {
    pub lens: bool,
    pub dark: bool,
    pub follows_system: bool,
    pub radius: Option<f64>,
    pub tint: Option<Rgba>,
    pub strength: f64,
    pub border: bool,
    pub shadow: bool,
    pub force_blur: bool,
    pub custom_tint: bool,
    pub clip: bool,
    pub clear: bool,
}

impl GlassStyle {
    pub fn shown_tint(self, tints: GlassTints) -> Option<Rgba> {
        let base = if self.follows_system {
            tints.system
        } else if self.dark {
            tints.dark
        } else {
            tints.light
        };
        self.tint
            .or_else(|| base.map(|[r, g, b, _]| [r, g, b, self.strength]))
    }

    pub(crate) fn shell(self, mut shell: super::Shell) -> super::Shell {
        if self.radius.is_some() || shell.radii == [0.; 4] {
            let limit = 0.5 * shell.frame.width.min(shell.frame.height).max(0.);
            shell.radii = [self.radius.unwrap_or(16.).clamp(0., limit); 4];
            shell.smooth = false;
        }
        shell
    }
}

pub fn glass_fill(
    theme: &Theme,
    dark: bool,
    shown: Option<Rgba>,
    alpha: f64,
    reduce_transparency: bool,
) -> Rgba {
    let color = shown.unwrap_or_else(|| theme.token("card"));
    let share = shown.map_or(alpha, |t| t[3]);
    let base = if dark { [0.17, 0.17, 0.18] } else { [1.; 3] };
    let mut fill = [0.; 4];
    for i in 0..3 {
        fill[i] = base[i] * (1. - share) + color[i] * share;
    }
    fill[3] = if reduce_transparency {
        1.
    } else if dark {
        0.94
    } else {
        0.97
    };
    fill
}
