use crate::Frame;
use loom_glass::{
    Recipe, Rect, Size, Style,
    builder::{Builder, Frame as ProgramFrame, Glass},
    plan::Plan,
};
use loom_runtime::display::{GlassStyle, Rgba};

pub fn program(
    style: GlassStyle,
    tint: Option<Rgba>,
    frame: Frame,
    radius: f64,
    viewport: Frame,
    scale: f64,
    active: bool,
    opacity: f64,
) -> Option<Vec<u8>> {
    if !(0.0..=1.0).contains(&opacity)
        || !style.lens
        || frame.width < 1.
        || frame.height < 1.
        || !loom_glass::sdf::usable(&[
            frame.x,
            frame.y,
            frame.x + frame.width,
            frame.y + frame.height,
        ])
        || !scale.is_finite()
        || scale <= 0.
        || !radius.is_finite()
        || ![viewport.width, viewport.height]
            .into_iter()
            .all(|n| n.is_finite() && n >= 1. && n * scale <= 32768.)
    {
        return None;
    }
    let recipe = Recipe {
        dark: style.dark,
        style: if style.clear {
            Style::Clear
        } else {
            Style::Regular
        },
        key_window: active,
        tint: tint
            .map(|color| loom_glass::tint_rule::tint(&color, style.dark, style.clear, active)),
        ..Recipe::default()
    };
    let rect = Rect::new(frame.x, frame.y, frame.width, frame.height);
    let radius = radius.clamp(0., frame.width.min(frame.height) / 2.);
    let mut scene = recipe.scene(
        "panel",
        Size::new(viewport.width, viewport.height),
        scale,
        &[(rect, radius)],
        1.,
    );
    scene.render_options.target_gamma = 2.2;
    let plan = Plan::new(&scene, 8.)?;
    let mut builder = Builder::new(ProgramFrame::window(plan.root_pixels));
    let mut glass = Glass::new(plan);
    glass.opacity = (opacity < 1.).then_some(opacity);
    if !builder.glass(&glass, None) {
        return None;
    }
    let program = builder.finish()?;
    let mut bytes = Vec::new();
    program.encode_into(&mut bytes).then_some(bytes)
}
