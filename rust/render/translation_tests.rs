#[test]
fn translated_rounded_stroke_keeps_its_edge_pixels() {
    use super::super::super::{
        BoxShape, Capture, Command, DisplayList, Frame, Layer, Quad, Revision,
    };
    use loom_render::geometry::Affine;

    for scale in [1., 2.] {
        let image = |translated| {
            let (x, y) = if translated { (0., 0.) } else { (20., 10.) };
            let quad = Quad {
                shape: BoxShape {
                    frame: Frame {
                        x,
                        y,
                        width: 53.,
                        height: 33.,
                    },
                    radii: [8., 0., 0., 8.],
                    smooth: false,
                },
                border_color: 0xe3e3e8ff,
                border: 2.,
                ..Default::default()
            };
            let commands = [
                Command::Group {
                    layer: 0,
                    children: 1,
                },
                Command::Quad(0),
            ];
            let layers = [Layer::Transform(Affine {
                tx: 20.,
                ty: 10.,
                ..Affine::IDENTITY
            })];
            let list = DisplayList {
                commands: if translated {
                    &commands
                } else {
                    &commands[1..]
                },
                layers: &layers,
                quads: &[quad],
                ..Default::default()
            };
            let revision = Revision {
                session: 1,
                display: 1,
                resources: 1,
            };
            Capture::open(90., 55., scale)
                .unwrap()
                .render(revision, list)
                .unwrap()
                .unwrap()
        };
        let reference = image(false);
        assert!(
            reference
                .pixels()
                .any(|pixel| pixel != reference.get_pixel(0, 0))
        );
        assert_eq!(reference, image(true));
    }
}
