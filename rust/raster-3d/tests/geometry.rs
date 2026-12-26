#![forbid(unsafe_code)]

use loom_raster_3d::{AsciiSets, Error, IDENTITY, Instance, MAX_SIDE, Mesh, Renderer, Scene, Surface, Vertex};

fn square(z: f32, color: u32) -> Instance {
    let vertices = [[-1., -1.], [1., -1.], [1., 1.], [-1., 1.]].map(|[x, y]| Vertex {
        position: [x, y, z],
        color: u32::MAX,
        normal: [0., 0., 1.],
        uv: [0.; 2],
    });
    Instance {
        mesh: Mesh::new(vertices.into(), vec![0, 1, 2, 0, 2, 3]).expect("square"),
        transform: IDENTITY,
        color,
        surface: Surface::default(),
    }
}

#[test]
fn coverage_and_depth_are_independent_of_lanes() {
    let mut renderer = Renderer::default();
    let near = square(0.25, 0xff00_ff00);
    let far = square(0.75, 0xff00_00ff);
    let mut scene = Scene { instances: vec![far, near], ..Default::default() };
    for lanes in [1, 2, 3, 4, 5, 6] {
        renderer.set_lanes(lanes);
        let image = renderer.draw(&scene, 71, 119).expect("draw");
        assert!(image.pixels.as_chunks::<4>().0.iter().all(|p| *p == [0, 255, 0, 255]));
        scene.instances.reverse();
    }
    let bytes = renderer.bytes();
    renderer.draw(&scene, 71, 119).expect("repeat");
    assert_eq!(bytes, renderer.bytes());
    renderer.release();
    assert_eq!(renderer.bytes(), 0);
}

#[test]
fn ascii_metadata_and_clear_follow_the_mode() {
    let mut renderer = Renderer::default();
    let mut scene = Scene::default();
    scene.view.ascii = true;
    scene.view.eye = [0., 0., 8.25];
    scene.view.background = 0x8000_00ff;
    let mut object = square(0.25, 0xff00_ff00);
    object.surface.ascii_style = 3;
    object.surface.ascii_set = scene.ascii_sets.index([0.75, 0.25, 1., 1.], [0., 1., 0., 0.5]);
    scene.instances.push(object);
    let image = renderer.draw(&scene, 1, 1).expect("ascii");
    assert_eq!(image.depth, [0.25]);
    assert_eq!(image.info, [[128, 3, 1, 189]]);
    assert_eq!(image.sets.len(), 8);
    assert_eq!(image.tints[1], [0., 1., 0., 0.5]);
    scene.instances.clear();
    let image = renderer.draw(&scene, 1, 1).expect("clear");
    assert_eq!(image.pixels, [128, 0, 0, 255]);
    assert_eq!(image.info, [[255, 0, 0, 128]]);
    scene.view.ascii = false;
    let image = renderer.draw(&scene, 1, 1).expect("normal");
    assert_eq!(image.pixels, [128, 0, 0, 128]);
    assert!(image.info.is_empty() && image.depth.is_empty() && image.tints.is_empty() && image.sets.is_empty());
}

#[test]
fn set_table_keeps_the_first_seven_overrides() {
    let mut table = AsciiSets::default();
    for i in 1..10 {
        let key = [i as f32, 1., 0., 1.];
        for _ in 0..2 {
            assert_eq!(table.index(key, [0.; 4]), if i < 8 { i } else { 0 });
        }
    }
}

#[test]
fn malformed_meshes_and_limits() {
    let mut renderer = Renderer::default();
    let mut scene = Scene::default();
    assert!(matches!(Mesh::new(Vec::new(), vec![u32::MAX, 0, 1]), Err(Error::InvalidMesh)));
    assert!(matches!(Mesh::new(Vec::new(), vec![0]), Err(Error::InvalidMesh)));
    for side in [0, MAX_SIDE + 1, usize::MAX] {
        assert_eq!(renderer.draw(&scene, side, 1).expect_err("width"), Error::InvalidSize);
        assert_eq!(renderer.draw(&scene, 1, side).expect_err("height"), Error::InvalidSize);
    }
    let mut object = square(0.5, u32::MAX);
    object.transform[0][1] = f32::NAN;
    scene.instances.push(object);
    assert_eq!(renderer.draw(&scene, 1, 1).expect("invalid matrix").pixels, [0; 4]);
    scene.instances.push(square(0.5, u32::MAX));
    scene.view.triangles = 1;
    assert_eq!(renderer.draw(&scene, 1, 1).expect("budget").pixels, [0; 4]);
}
