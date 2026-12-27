#![forbid(unsafe_code)]

use loom_render::{
    Frame,
    list::{Command, Layer},
    runtime::{Bindings, Display},
    scene_drawing::SceneDrawing,
};
use loom_runtime::display::{
    Cap, Command as Item, Effect, Join, MaskKind, MaskOperand, Scene, Shell, Step,
};

struct Resources;
impl Bindings for Resources {}

#[test]
fn nested_path_stencils_keep_the_outer_content_split() {
    let frame = Frame {
        x: 12.,
        y: 5.,
        width: 64.,
        height: 32.,
    };
    let mut scene = Scene::default();
    scene.masks.push(MaskOperand::Path {
        trim: None,
        data: "M0 0L24 16L8 6Z".into(),
        outline: vec![],
        stroke: 0.,
        cap: Cap::Butt,
        join: Join::Miter,
        even_odd: true,
    });
    let mask = |kind, end, stencil| Step::Group {
        effect: Effect::Mask {
            kind,
            bounds: frame,
            operand: 0,
            stencil,
        },
        end,
    };
    let fill = Step::Fill {
        shell: Shell {
            frame,
            radii: [0.; 4],
            smooth: false,
        },
        color: [1.; 4],
    };
    scene.commands = [
        mask(MaskKind::Content, 4, 3),
        mask(MaskKind::Path, 3, u32::MAX),
        fill,
        fill,
    ]
    .map(|step| Item {
        element: 0,
        instance: 0,
        step,
    })
    .into();
    let drawing = SceneDrawing::new(&scene, frame, &Resources, &Display::default()).unwrap();
    let list = drawing.list();
    assert!(matches!(
        list.layers,
        [
            Layer::Mask { content: 3, .. },
            Layer::Mask { content: 1, .. }
        ]
    ));
    assert!(matches!(
        list.commands,
        [
            Command::Group { children: 4, .. },
            Command::Group { children: 2, .. },
            Command::Quad(_),
            Command::Path(_),
            Command::Quad(_)
        ]
    ));
    assert_eq!(list.paths[0].transform.tx, frame.x);
}
#[test]
fn stroked_path_stencils_only_keep_the_sampled_span() {
    let frame = Frame { x: 8., y: 12., width: 40., height: 40. };
    let mut scene = Scene::default();
    let fill = Step::Fill { shell: Shell { frame, radii: [0.; 4], smooth: false }, color: [1.; 4] };
    scene.commands = [
        Step::Group {
            effect: Effect::Mask { kind: MaskKind::Path, bounds: frame, operand: 0, stencil: u32::MAX },
            end: 2,
        },
        fill,
    ].map(|step| Item { element: 0, instance: 0, step }).into();

    for (trim, points) in [
        ([0.25, 0.75], &[5., 4., 15., 4.][..]),
        ([0.0, 0.0], &[][..]),
    ] {
        scene.masks = vec![MaskOperand::Path {
            trim: Some(trim),
            data: "M0 4 L20 4".into(),
            outline: vec![],
            stroke: 2.,
            cap: Cap::Butt,
            join: Join::Miter,
            even_odd: false,
        }];
        let display = SceneDrawing::new(&scene, frame, &Resources, &Display::default()).unwrap();
        assert_eq!(display.list().coordinates, points);
    }
}
