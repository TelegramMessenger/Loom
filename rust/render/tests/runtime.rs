#![forbid(unsafe_code)]
use loom_render::{Frame, list::Error, runtime::*};
use loom_runtime::{
    binary::DecodeProfile,
    document::decode,
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{PageLayout, TextHost, TextItem},
    },
    model::Trust,
    session::Session,
};

struct Lines;
impl TextHost for Lines {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer {
            size: Size {
                width: item.text.encode_utf16().count() as f64 * 8.,
                height: 16.,
            },
            reusable: true,
        }
    }
    fn image(&mut self, _: &str) -> Size {
        Size {
            width: 16.,
            height: 16.,
        }
    }
}

#[test]
fn layout_display_is_borrowed_with_its_absolute_clips() {
    let bytes = include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb");
    let mut session =
        Session::open(decode(bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let mut page = PageLayout::default();
    let mut display = Display::default();
    let viewport = Size {
        width: 400.,
        height: 700.,
    };
    page.show(&mut session, &mut Lines, viewport).unwrap();
    page.display(viewport, Grid::default(), &mut display);
    let input = Input::from(&display);
    input.validate().unwrap();
    let Input::Runtime(frame) = input else {
        panic!()
    };
    assert!(std::ptr::eq(frame.display, &display));
    assert!(display.ops.iter().any(|op| matches!(op, Op::Text { .. })));
    let full = display.ops.len();
    page.display(
        Size {
            height: 1.,
            ..viewport
        },
        Grid::default(),
        &mut display,
    );
    Input::from(&display).validate().unwrap();
    assert!(display.ops.len() < full);
    assert!(display.layers.iter().all(|l| l.clip.height <= 1.));
}

#[test]
fn malformed_runtime_tables_are_refused_before_indexing() {
    let mut display = Display::default();
    let frame = Frame {
        width: 10.,
        height: 20.,
        ..Default::default()
    };
    let layer = DisplayLayer {
        element: 1,
        instance: 2,
        frame,
        clip: frame,
        opacity: 1.,
        ops: 0,
    };
    let op = Op::Fill {
        frame,
        color: [1., 0., 0.5, 0.5],
        radius: 0.,
        ellipse: true,
    };
    display.ops.push(op);
    assert_eq!(Input::from(&display).validate(), Err(Error::Index));
    display.layers.push(layer);
    display.layers.push(DisplayLayer {
        ops: u32::MAX,
        ..layer
    });
    assert_eq!(Input::from(&display).validate(), Err(Error::Index));
    display.layers[1].ops = 1;
    display.layers.push(layer);
    assert_eq!(Input::from(&display).validate(), Err(Error::Index));
    display.layers.pop();
    display.layers[0].opacity = f64::NAN;
    assert_eq!(Input::from(&display).validate(), Err(Error::Geometry));
    let rect = rectangle(op, 0.5).unwrap();
    assert_eq!(rect.shape.radii, [5.; 4]);
    assert_eq!(rect.color, 0xff008040);
}

#[test]
fn layer_pose_rotates_then_scales_about_the_absolute_center() {
    let frame = Frame {
        x: 5.,
        y: 6.,
        width: 20.,
        height: 12.,
    };
    assert_eq!(
        transform(frame, Pose::default()).unwrap(),
        loom_render::geometry::Affine::IDENTITY
    );
    let pose = Pose {
        offset: [4., -1.],
        scale: [2., 0.25, 1.5],
        rotation: 90.,
        flips: false,
    };
    let t = transform(frame, pose).unwrap();
    assert_eq!(t.apply(15., 12.), (19., 11.));
    assert_eq!(t.apply(16., 12.), (19., 14.));
    assert_eq!(t.apply(15., 16.), (17., 11.));
    assert_eq!(
        transform(
            frame,
            Pose {
                rotation: f64::NAN,
                ..pose
            }
        ),
        Err(Error::Geometry)
    );
}

#[test]
fn solid_batches_validate_every_layer_and_operation() {
    let mut display = Display::default();
    let frame = Frame {
        width: 10.,
        height: 12.,
        ..Default::default()
    };
    let layer = DisplayLayer {
        element: 1,
        instance: 2,
        frame,
        clip: frame,
        opacity: 1.,
        ops: 0,
    };
    let fill = |color| Op::Fill {
        frame,
        color,
        radius: 0.,
        ellipse: false,
    };
    display
        .layers
        .extend([layer, DisplayLayer { ops: 16, ..layer }]);
    display.ops.resize(32, fill([1.; 4]));
    let solid = |d: &Display| Input::from(d).validated_solid_clip();
    assert_eq!(solid(&display), Ok(Some(frame)));
    let picture = loom_render::list::Picture {
        handle: 1,
        time: 0.,
        shape: loom_render::list::BoxShape {
            frame,
            ..Default::default()
        },
        image: frame,
        tint: None,
        opacity: 1.,
        grows: 0.,
    };
    let binding = loom_render::bindings::Prepared {
        hosted_pictures: &[(layer.instance, picture)],
        ..Default::default()
    };
    let bound = RuntimeFrame {
        display: &display,
        resources: &binding,
    };
    assert_eq!(bound.hosted_picture(layer.instance).unwrap().handle, 1);
    assert!(bound.hosted_picture(layer.instance + 1).is_none());
    assert_eq!(Input::Runtime(bound).validated_solid_clip(), Ok(None));
    let exit = loom_render::bindings::Prepared {
        departing_pictures: &[(true, picture)],
        ..Default::default()
    };
    assert_eq!(Input::Runtime(RuntimeFrame {
        display: &display, resources: &exit,
    }).validated_solid_clip(), Ok(None));
    display.layers[1].clip.x = 1.;
    assert_eq!(solid(&display), Ok(None));
    display.layers[1].clip.x = 0.;
    display.layers[0].opacity = 0.4;
    assert_eq!(solid(&display), Ok(None));
    display.layers[0].opacity = 1.;
    display.ops[31] = fill([1., 1., 1., 0.75]);
    assert_eq!(solid(&display), Ok(None));
    display.ops[31] = fill([1., f64::NAN, 1., 1.]);
    assert_eq!(solid(&display), Err(Error::Geometry));
    display.layers[1].ops = 40;
    assert_eq!(solid(&display), Err(Error::Index));
}

#[test]
fn prepared_rows_are_borrowed_by_instance_and_failed_placement_is_atomic() {
    use loom_render::{
        TableRange,
        bindings::{Content, Instance as Binding, Prepared},
        text::*,
    };
    use loom_runtime::layout::text::{FirstLineIndent, LineGrid};
    let measured = [
        MeasuredLine {
            width: 30.,
            right_to_left: false,
        },
        MeasuredLine {
            width: 10.,
            right_to_left: true,
        },
    ];
    let flow = TextFlow::measure(
        &measured,
        LineGrid::field_line(15., 10.),
        50.,
        FirstLineIndent::new(0., 50., false),
        false,
    );
    let mut rows = vec![];
    let range = place_lines(&mut rows, 27, &flow, [3., 5.], TextAlignment::Start, true).unwrap();
    assert_eq!(range.start, 0);
    assert_eq!(range.count, 2);
    assert_eq!(
        place_lines(
            &mut rows,
            27,
            &flow,
            [f64::NAN, 5.],
            TextAlignment::Start,
            true
        ),
        Err(Error::Geometry)
    );
    assert_eq!(rows.len(), 2);
    let bindings = [
        Binding {
            content: Content::Text(TableRange {
                start: u32::MAX,
                count: 2,
            }),
            ..Default::default()
        },
        Binding {
            content: Content::Text(range),
            ..Default::default()
        },
    ];
    let table = Prepared {
        instances: &bindings,
        lines: &rows,
        ..Default::default()
    };
    let frame = Frame::default();
    let mut layer = DisplayLayer {
        element: 777,
        instance: 1,
        frame,
        clip: frame,
        opacity: 1.,
        ops: 0,
    };
    let placed = table.text(&layer, frame, [0.; 4], Align::Start).unwrap();
    assert_eq!(placed.as_ptr(), rows.as_ptr());
    assert_eq!(placed[0].block, 27);
    assert_eq!([placed[0].baseline, placed[1].baseline], [15., 30.]);
    assert_eq!(placed[1].line, 1);
    assert_eq!(table.picture(&layer, frame).unwrap_err(), Error::Resource);
    for index in [0, u32::MAX] {
        layer.instance = index;
        assert_eq!(
            table
                .text(&layer, frame, [0.; 4], Align::Start)
                .unwrap_err(),
            Error::Index
        );
    }
}

#[test]
fn directional_images_flip_about_the_center_only_in_right_to_left_layouts() {
    let frame = Frame {
        x: 10.,
        y: 4.,
        width: 40.,
        height: 20.,
    };
    for flips in [false, true] {
        for rtl in [false, true] {
            let pose = resolved_pose(
                Pose {
                    flips,
                    ..Pose::default()
                },
                rtl,
            );
            let t = transform(frame, pose).unwrap();
            assert_eq!(t.apply(30., 14.), (30., 14.));
            assert_eq!(t.apply(12., 7.), (if flips && rtl { 48. } else { 12. }, 7.));
        }
    }
}

#[test]
fn composed_ranges_consume_the_display_once_in_order() {
    use loom_render::{
        TableRange,
        list::{Command, DisplayList, Layer},
    };
    let mut d = Display::default();
    let frame = Frame {
        x: 0.,
        y: 0.,
        width: 20.,
        height: 20.,
    };
    for i in 0..3 {
        d.layers.push(DisplayLayer {
            element: i,
            instance: i,
            frame,
            clip: frame,
            opacity: 1.,
            ops: i,
        });
        d.ops.push(Op::Fill {
            frame,
            color: [1.; 4],
            radius: 0.,
            ellipse: false,
        });
    }
    let range = |start, count| Command::Layers(TableRange { start, count });
    let validate = |commands: &[Command]| {
        let list = DisplayList {
            commands,
            layers: &[Layer::Opacity(0.5)],
            ..Default::default()
        };
        RuntimeFrame {
            display: &d,
            resources: &(),
        }
        .compose(list)
        .validate()
    };
    let group = Command::Group {
        layer: 0,
        children: 1,
    };
    assert_eq!(validate(&[range(0, 1), group, range(1, 2)]), Ok(()));
    for commands in [
        [range(0, 1), range(2, 1)],
        [range(0, 2), range(1, 2)],
        [range(0, 1), range(1, 1)],
        [range(0, 0), range(0, 3)],
        [range(0, 2), range(2, u32::MAX)],
    ] {
        assert_eq!(validate(&commands), Err(Error::Index));
    }
    assert!(
        DisplayList {
            commands: &[range(0, 3)],
            ..Default::default()
        }
        .validate()
        .is_err()
    );
}

#[test]
fn real_session_skips_all_idle_work_and_keeps_its_buffers() {
    let bytes = include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb");
    let mut session =
        Session::open(decode(bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let mut page = PageLayout::default();
    let mut cache = DisplayCache::new(9);
    let size = Size {
        width: 400.,
        height: 700.,
    };
    let grid = Grid::default();
    page.show(&mut session, &mut Lines, size).unwrap();
    assert!(cache.refresh(&mut page, size, grid, 3).unwrap());
    let first = cache.revision();
    let ops = cache.display().ops.as_ptr();
    let layers = cache.display().layers.as_ptr();
    for _ in 0..10_000 {
        assert!(!cache.refresh(&mut page, size, grid, 3).unwrap());
        assert_eq!(cache.revision(), first);
        assert_eq!(cache.display().layers.as_ptr(), layers);
        assert_eq!(cache.display().ops.as_ptr(), ops);
    }
    assert!(cache.refresh(&mut page, size, grid, 4).unwrap());
    assert_eq!(cache.revision().display, first.display);
    assert_eq!(cache.revision().resources, 4);
    assert_eq!(cache.display().ops.as_ptr(), ops);
    assert!(
        cache
            .refresh(
                &mut page,
                size,
                Grid {
                    factor: 1.,
                    backing: 2.
                },
                4
            )
            .unwrap()
    );
    assert_eq!(cache.revision().display, first.display + 1);
    assert!(
        cache
            .refresh(&mut page, Size { height: 1., ..size }, grid, 4)
            .unwrap()
    );
    assert_eq!(cache.revision().display, first.display + 2);
    assert!(
        cache
            .frame(&page)
            .display
            .layers
            .iter()
            .all(|l| l.clip.height <= 1.)
    );
    assert!(matches!(
        cache.refresh(
            &mut page,
            size,
            Grid {
                factor: f64::NAN,
                backing: 1.
            },
            4
        ),
        Err(Error::Surface)
    ));
}

#[test]
fn display_preserves_mirrored_zero_and_directional_text_alignment() {
    let bytes = include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb");
    let viewport = Size {
        width: 400.,
        height: 700.,
    };
    let capture = |rtl| {
        let mut session =
            Session::open(decode(bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
        let mut page = PageLayout::default();
        page.layout.right_to_left = rtl;
        page.show(&mut session, &mut Lines, viewport).unwrap();
        let mut display = Display::default();
        page.display(viewport, Grid::default(), &mut display);
        let root = page.root();
        let mut text = Vec::new();
        for (index, layer) in display.layers.iter().enumerate() {
            let offset = layer_pose(&page, layer).offset[0];
            if layer.element == root {
                assert_eq!(offset.to_bits(), 0f64.to_bits());
            }
            for op in display.ops(index) {
                if let Op::Text { align, .. } = op {
                    text.push((layer.instance, offset.to_bits(), *align));
                }
            }
        }
        text
    };
    let left = capture(false);
    let right = capture(true);
    assert!(left.iter().any(|&(i, x, a)| x == 0
        && a == Align::Start
        && right.contains(&(i, (-0f64).to_bits(), Align::End))));
}

#[test]
fn entering_media_only_asks_for_visible_frames() {
    use loom_render::page_paint::PagePaint;
    use loom_runtime::{display::Stage, model::SlotId, session::{Event, Input}};

    let hex = "4c4f4f4d060008000776697369626c65056669727374056f74686572046e6f6e650574686972641467726f7740302e312f302e322f656173654f7574137374727563747572616c416e696d6174696f6e01010700010101000101010000061700031d0005020a0003300b000330001700041d0005030a0003300b00033033000504001700041d0005050a0003300b0003303300050600130000030001020f000126010001030200000104050000080004333333333333d33f00";
    let data: Vec<u8> = (0..hex.len()).step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i+2], 16).unwrap())
        .collect();
    let doc = decode(&data, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(doc, Trust::App).unwrap();
    let mut page = PageLayout::default();
    let size = Size { width: 100., height: 100. };
    let mut display = Display::default();
    page.show(&mut session, &mut Lines, size).unwrap();
    page.display_at(Stage::at(0.), size, Grid::default(), &mut display);
    session.step(&[Event::Set(SlotId(0), Input::Bool(true))]).unwrap();
    page.show(&mut session, &mut Lines, size).unwrap();
    let source = PagePaint::new(&session);
    for (time, expected) in [(0., &["other"][..]), (0.1, &["first", "other", "third"][..]), (1., &["first", "other", "third"][..])] {
        page.display_at(Stage::at(time), size, Grid::default(), &mut display);
        let names: Vec<_> = source.presented_media(&page, &display)
            .map(|entry| entry.unwrap().1.source.to_string())
            .collect();
        assert_eq!(names, expected);
    }
}

#[test]
fn media_inside_an_invisible_stack_does_not_ask_the_host() {
    use loom_render::{TableRange, page_paint::PagePaint};
    use loom_runtime::{
        layout::tree::Kind,
        model::{Property, PropertyValue, Value},
    };
    for alpha in [0, 1] {
        let mut doc = decode(
            include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb"),
            DecodeProfile::Bundled,
        )
        .unwrap();
        let media = doc
            .tree
            .nodes
            .iter()
            .position(|n| n.kind == Kind::Text as u8)
            .unwrap();
        doc.tree.nodes[media].kind = Kind::Media as u8;
        for (node, props) in [
            (doc.root.0 as usize, vec![(22, Value::Int(alpha))]),
            (
                media,
                vec![
                    (10, Value::Int(60)),
                    (11, Value::Int(32)),
                    (29, Value::String(doc.title)),
                ],
            ),
        ] {
            doc.tree.nodes[node].properties = TableRange {
                start: doc.tree.properties.len() as u32,
                count: props.len() as u32,
            };
            for (key, v) in props {
                doc.tree.properties.push(Property {
                    key,
                    value: PropertyValue::Constant(v),
                });
            }
        }
        let mut session = Session::open(doc, Trust::App).unwrap();
        let mut page = PageLayout::default();
        let size = Size {
            width: 400.,
            height: 700.,
        };
        page.show(&mut session, &mut Lines, size).unwrap();
        let mut display = Display::default();
        page.display(size, Grid::default(), &mut display);
        let source = PagePaint::new(&session);
        let layer = display
            .layers
            .iter()
            .find(|l| source.media_slot(l).unwrap().is_some())
            .unwrap();
        assert_eq!(
            source.visible_media_slot(&page, layer).unwrap().is_some(),
            alpha == 1
        );
        page.display_at(loom_runtime::display::Stage::at(0.), size, Grid::default(), &mut display);
        let presented = source.presented_media(&page, &display).collect::<Result<Vec<_>, _>>().unwrap();
        assert_eq!(presented.len(), alpha as usize);
    }
}

#[test]
fn session_media_resolves_child_pages_only_for_visible_slots() {
    use loom_render::{TableRange, page_paint::PagePaint};
    use loom_runtime::{
        layout::tree::Kind,
        model::{Property, PropertyValue, Value},
    };
    let mut doc = decode(
        include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb"),
        DecodeProfile::Bundled,
    )
    .unwrap();
    let title = doc.title;
    let node = doc
        .tree
        .nodes
        .iter_mut()
        .find(|n| n.kind == Kind::Text as u8)
        .unwrap();
    node.kind = Kind::Media as u8;
    node.properties = TableRange {
        start: doc.tree.properties.len() as u32,
        count: 5,
    };
    for (key, v) in [
        (10, Value::Int(60)),
        (11, Value::Int(32)),
        (29, Value::String(title)),
        (19, Value::Int(25)),
        (170, Value::Int(9)),
    ] {
        doc.tree.properties.push(Property {
            key,
            value: PropertyValue::Constant(v),
        });
    }
    let expected = doc.constants.string(title).unwrap().to_owned();
    let mut session = Session::open(doc, Trust::App).unwrap();
    let mut page = PageLayout::default();
    let size = Size {
        width: 400.,
        height: 700.,
    };
    page.show(&mut session, &mut Lines, size).unwrap();
    let mut display = Display::default();
    page.display(size, Grid::default(), &mut display);
    let source = PagePaint::new(&session);
    let empty = Display::default();
    let mut hosted = vec![];
    source
        .hosted_pages(&display, &mut hosted, |layer, slot| {
            assert_eq!(slot.source, expected);
            assert_eq!(slot.playback, Value::Int(9));
            assert_eq!(
                slot.identity,
                session.instances()[layer.instance as usize].identity
            );
            assert_eq!(source.image_name(layer)?, Some(expected.as_str()));
            assert_eq!(source.corners(&page, layer)?.radii, [16.; 4]);
            Ok(Some(RuntimeFrame {
                display: &empty,
                resources: &(),
            }))
        })
        .unwrap();
    assert_eq!(hosted.len(), 1);
    let bindings = loom_render::bindings::Prepared {
        page: Some(source),
        layout: Some(&page),
        hosted: &hosted,
        ..Default::default()
    };
    let input = RuntimeFrame {
        display: &display,
        resources: &bindings,
    };
    assert!(std::ptr::eq(
        input.hosted(hosted[0].instance).unwrap().display,
        &empty
    ));
    assert!(
        Input::Runtime(input)
            .validated_solid_clip()
            .unwrap()
            .is_none()
    );
    let mut invalid = display.layers[0];
    invalid.instance = u32::MAX;
    let failing = Display::default();
    let mut buffer = hosted.clone();
    let reader = PagePaint::new(&session);
    assert!(reader.media_slot(&invalid).is_err());
    reader
        .hosted_pages(&failing, &mut buffer, |_, _| unreachable!())
        .unwrap();
    assert!(buffer.is_empty());
}

impl loom_runtime::access::AccessHost for Lines {}

#[test]
fn page_snapshot_supplies_the_display_and_its_idle_revision() {
    use loom_render::bindings::{PageScene, Prepared};
    use loom_runtime::page::{Page, Surface};
    let bytes = include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb");
    let surface = Surface {
        viewport: Size {
            width: 400.,
            height: 700.,
        },
        ..Surface::default()
    };
    let mut page = Page::open_bytes(bytes, Trust::App, &[], &[], surface, &mut Lines).unwrap();
    let snapshot = page.snapshot().unwrap();
    let scene = PageScene::new(&snapshot, Prepared::default());
    assert!(std::ptr::eq(scene.frame().display, snapshot.display));
    assert!(std::ptr::eq(
        scene.frame().resources.layout().unwrap(),
        snapshot.layout
    ));
    let original = scene.revision();
    let next = page.step(&[], &[], surface, &mut Lines).unwrap();
    let idle = PageScene::new(&next, Prepared::default());
    assert_eq!(idle.revision(), original);
    let changed = page
        .step(
            &[],
            &[],
            Surface {
                resources: 1,
                ..surface
            },
            &mut Lines,
        )
        .unwrap();
    let next = PageScene::new(&changed, Prepared::default()).revision();
    assert_eq!(next.session, original.session);
    assert_ne!(next.resources, original.resources);
}

#[test]
fn visible_text_uses_session_content_and_reuses_unchanged_shaping() {
    use loom_render::{
        bindings::{PageScene, Prepared},
        list::{Revision, TextLine},
        page_text::PageText,
    };
    use loom_runtime::page::{Page, Surface};
    let bytes = include_bytes!("../../../Tests/Fixtures/format/format.v9.loomb");
    let surface = Surface {
        viewport: Size {
            width: 400.,
            height: 700.,
        },
        ..Surface::default()
    };
    let mut page = Page::open_bytes(bytes, Trust::App, &[], &[], surface, &mut Lines).unwrap();
    let snapshot = page.snapshot().unwrap();
    let mut rows = PageText::default();
    let mut count = 0;
    assert!(
        rows.prepare(&snapshot, |r, out| {
            assert!(!r.properties.is_empty());
            assert!(r.inner.width > 0.);
            assert_eq!(r.origin(r.inner.height), [r.inner.x, r.inner.y]);
            let pos = r.origin(16.);
            out.spoiler(r.inner)?;
            out.background(loom_render::page_text::TextBackground {
                frame: r.inner, radius: 2., color: 0x123456ff,
            })?;
            count += 1;
            out.line(TextLine {
                block: r.instance,
                line: 0,
                x: pos[0] as f32,
                baseline: pos[1] as f32 + 12.,
                scale: 1.,
                opacity: 1.,
                tint: None,
            })
        })
        .unwrap()
    );
    let revision = Revision::from(&snapshot);
    let scene = PageScene::new(
        &snapshot,
        Prepared {
            text_rows: Some((&rows, revision)),
            ..Prepared::default()
        },
    );
    let frame = scene.frame();
    let mut seen = 0;
    for (i, layer) in frame.display.layers.iter().enumerate() {
        for &op in frame.display.ops(i) {
            if let Op::Text {
                frame: rect,
                color,
                align,
            } = op
            {
                let runs = frame.resources.text(layer, rect, color, align).unwrap();
                assert_eq!(runs.len(), 1);
                let backgrounds = frame.resources.text_backgrounds(layer).unwrap();
                assert_eq!(backgrounds.len(), 1);
                assert_eq!(backgrounds[0].color, 0x123456ff);
                assert_eq!(frame.resources.text_spoilers(layer).unwrap(), &[backgrounds[0].frame]);
                assert_eq!(runs[0].block, layer.instance);
                assert!(frame.resources.attachments(layer).unwrap().is_empty());
                seen += 1;
            }
        }
    }
    assert!(count > 0);
    assert_eq!(count, seen);
    let idle = page.step(&[], &[], surface, &mut Lines).unwrap();
    assert!(
        !rows
            .prepare(&idle, |_, _| panic!("idle page reshaped text"))
            .unwrap()
    );
    let changed = page
        .step(
            &[],
            &[],
            Surface {
                resources: 1,
                ..surface
            },
            &mut Lines,
        )
        .unwrap();
    let invalid = PageScene::new(
        &changed,
        Prepared {
            text_rows: Some((&rows, revision)),
            ..Prepared::default()
        },
    );
    let layer = changed
        .display
        .layers
        .iter()
        .enumerate()
        .find(|(i, _)| {
            changed
                .display
                .ops(*i)
                .iter()
                .any(|v| matches!(v, Op::Text { .. }))
        })
        .unwrap()
        .1;
    assert!(matches!(
        invalid.frame().resources.attachments(layer),
        Err(Error::Resource)
    ));
    assert_eq!(
        rows.prepare(&changed, |_, _| Err(Error::Resource)),
        Err(Error::Resource)
    );
    assert!(rows.revision().is_none());
    assert!(matches!(rows.lines(layer), Err(Error::Resource)));
    assert!(rows.prepare(&changed, |_, _| Ok(())).unwrap());
    assert!(rows.lines(layer).unwrap().is_empty());
}

#[test]
fn an_idle_parent_observes_child_frames_assets_replacement_and_removal() {
    use loom_render::{bindings::HostedRevisions, list::Revision};
    let mut clock = HostedRevisions::default();
    let root = Revision {
        session: 1,
        display: 10,
        resources: 3,
    };
    let child = Revision {
        session: 2,
        display: 9,
        resources: 5,
    };
    let first = clock.apply(root, &[(21, child)]).unwrap();
    for _ in 0..10_000 {
        assert_eq!(clock.apply(root, &[(21, child)]).unwrap(), first);
    }
    let moved = Revision {
        display: 11,
        ..root
    };
    let own = clock.apply(moved, &[(21, child)]).unwrap();
    assert_eq!(own.resources, first.resources);
    assert_ne!(own.display, first.display);
    let child = Revision {
        display: 10,
        ..child
    };
    let scrolled = clock.apply(moved, &[(21, child)]).unwrap();
    assert_ne!(scrolled.resources, own.resources);
    let child = Revision {
        resources: 6,
        ..child
    };
    let avatar = clock.apply(moved, &[(21, child)]).unwrap();
    assert_ne!(avatar.resources, scrolled.resources);
    assert_eq!(
        clock.apply(moved, &[(21, child), (21, child)]),
        Err(Error::Index)
    );
    assert_eq!(clock.apply(moved, &[(21, child)]).unwrap(), avatar);
    let replaced = clock.apply(moved, &[(22, child)]).unwrap();
    assert_ne!(replaced.resources, avatar.resources);
    let removed = clock.apply(moved, &[]).unwrap();
    assert_ne!(replaced.resources, removed.resources);
}

#[test]
fn primary_scene_answers_world_queries_and_ticks_before_the_next_layout() {
    use loom_compiler::{Options, libraries::Libraries};
    use loom_render::scene_pictures::ScenePictures;
    use loom_runtime::page::{Page, Surface};
    let libraries = Libraries::standard();
    let source = r#"
import g3d
state x = 0
state elapsed = 0
state countTicks = 0
state destination = 0
state closest = 0
state unreachable = false
on tick(dt) {
    x = g3d.position("cube")[0]
    elapsed = g3d.time()
    countTicks += 1
    let path = g3d.navPath(0, 0, 0, 9, 0, 2)
    destination = path[count(path) - 1][0]
    closest = g3d.navNearest(9, 0, 2)[2]
    unreachable = g3d.navPath(0, 0, 0, nil, nil, nil) == nil
}
Scene3D(shadows: false) {
    Mesh(.box).position([2, 0, 0]).id("cube")
    Mesh(.box).size([6,1,6]).position([0,-0.5,0]).navmesh()
    Mesh(.box).size([2,1,6]).position([4,-0.5,0]).navmesh()
    Mesh(.box).size([6,1,6]).position([8,-0.5,0]).navmesh()
}.frame(width: 64, height: 64)
"#;
    let bytes = loom_compiler::compile(
        source,
        &Options {
            trust: loom_compiler::Trust::App,
            prelude: None,
            libraries: &libraries,
            resolver: None,
            source_id: None,
            lints: false,
            pixels: false,
        },
    )
    .unwrap()
    .document
    .encoded()
    .unwrap();
    let surface = Surface {
        viewport: Size {
            width: 64.,
            height: 64.,
        },
        ..Surface::default()
    };
    let mut page = Page::open_bytes(&bytes, Trust::App, &[], &[], surface, &mut Lines).unwrap();
    let mut scenes = ScenePictures::default();
    scenes
        .prepare_frame(&page.snapshot().unwrap(), 1., true)
        .unwrap();
    assert_eq!(scenes.images().len(), 1);
    for (now, ticks, time) in [
        (0., 0., 0.),
        (1. / 120., 0., 0.),
        (1. / 60., 1., 0.0167),
        (1. / 60., 1., 0.0167),
        (2. / 60., 2., 0.0333),
    ] {
        let frame = page
            .step(&[], &[], Surface { now, ..surface }, &mut Lines)
            .unwrap();
        let state = frame.session.state();
        let number = |index: usize| frame.session.values().double(state[index]).unwrap();
        assert_eq!(number(2), ticks);
        if ticks > 0. {
            assert_eq!(number(3), 9.);
            assert_eq!(number(4), 2.);
            assert!(frame.session.values().truth(state[5]).unwrap());
        }
        assert_eq!(number(1), time);
        assert_eq!(number(0), if ticks == 0. { 0. } else { 2. });
        scenes.prepare_frame(&frame, 1., true).unwrap();
    }
}
