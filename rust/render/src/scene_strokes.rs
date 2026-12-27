use crate::list::{Command, Error, Path, PathStyle};
use crate::runtime::packed;
use crate::scene_masks::ScenePaths;
use crate::{Frame, TableRange};
use loom_runtime::display::{Rgba, Stroke};

impl ScenePaths {
    pub(super) fn stroked(
        &mut self,
        data: &str,
        frame: Frame,
        fits: bool,
        fill: Option<Rgba>,
        even_odd: bool,
        stroke: Stroke,
    ) -> Result<(Command, Option<Command>), Error> {
        if stroke.dash.count != 0 || stroke.trim.is_some_and(|trim| trim != [0., 1.]) {
            return Err(Error::Effect);
        }
        let edge = PathStyle::Stroke {
            width: stroke.width as f32,
            miter: 10.,
            cap: stroke.cap as u32,
            join: stroke.join as u32,
            dash: TableRange::default(),
        };
        let color = packed(stroke.color, 1.);
        let Some(fill) = fill else {
            return Ok((self.path(data, frame, fits, edge, color)?, None));
        };
        let body = self.path(
            data,
            frame,
            fits,
            PathStyle::Fill { even_odd },
            packed(fill, 1.),
        )?;
        let Command::Path(index) = body else {
            return Err(Error::Index);
        };
        let path = *self.paths.get(index as usize).ok_or(Error::Index)?;
        let index = self.paths.len() as u32;
        self.paths.push(Path {
            style: edge,
            color,
            ..path
        });
        Ok((body, Some(Command::Path(index))))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::scene_drawing::SceneDrawing;
    use loom_runtime::display::{
        Cap, Command as SceneCommand, Effect, Join, MaskKind, Scene, Step,
    };

    #[test]
    fn filled_outline_counts_both_draws_inside_a_content_mask() {
        let frame = Frame {
            x: 8.,
            y: 6.,
            width: 40.,
            height: 20.,
        };
        let mut scene = Scene::default();
        scene.paths.push("M0 0 L10 0 L10 10 Z".into());
        let path = |fill, stroke| Step::Path {
            path: 0,
            frame,
            fits: true,
            fill,
            even_odd: true,
            stroke,
        };
        let stroke = Stroke {
            width: 1.5,
            color: [0., 0., 1., 1.],
            cap: Cap::Round,
            join: Join::Bevel,
            phase: 0.,
            trim: None,
            dash: TableRange::default(),
        };
        for step in [
            Step::Group {
                effect: Effect::Mask {
                    operand: 0,
                    kind: MaskKind::Content,
                    bounds: frame,
                    stencil: 2,
                },
                end: 3,
            },
            path(Some([1.; 4]), Some(stroke)),
            path(None, Some(stroke)),
        ] {
            scene.commands.push(SceneCommand {
                element: 0,
                instance: 0,
                step,
            });
        }
        let drawing = SceneDrawing::new(&scene, frame, &(), &crate::runtime::Display::default()).unwrap();
        let list = drawing.list();
        assert!(matches!(
            list.commands,
            [
                Command::Group { children: 3, .. },
                Command::Path(0),
                Command::Path(1),
                Command::Path(2)
            ]
        ));
        assert!(matches!(
            list.layers,
            [crate::list::Layer::Mask { content: 2, .. }]
        ));
        assert!(matches!(
            list.paths[0].style,
            PathStyle::Fill { even_odd: true }
        ));
        assert!(matches!(
            list.paths[1].style,
            PathStyle::Stroke {
                width: 1.5,
                cap: 1,
                join: 2,
                ..
            }
        ));
        assert_eq!(list.paths[1].color, 0x0000ffff);
        assert_eq!(list.paths[0].verbs, list.paths[1].verbs);
        assert_eq!(list.paths[0].coordinates, list.paths[1].coordinates);
    }
}

#[cfg(test)]
#[test]
fn partial_path_retains_complete_verbs_and_enforces_the_source_limit() {
    let mut paths = ScenePaths::default();
    let style = PathStyle::Fill { even_odd: false };
    paths
        .path("M0 0 L5 7 C1 2", Frame::default(), false, style, 0xff)
        .unwrap();
    assert_eq!(paths.verbs, [0, 1]);
    assert_eq!(paths.coordinates, [0., 0., 5., 7.]);
    let oversized = " ".repeat(loom_vectors::path::MAX_BYTES + 1);
    assert!(matches!(
        paths.path(&oversized, Frame::default(), false, style, 0xff),
        Err(Error::Limit)
    ));
    assert_eq!(paths.paths.len(), 1);
}
