use super::*;
use crate::{IDENTITY, Mesh, Renderer, Surface, Vertex};
use std::sync::Arc;

fn sheet(z: f32, color: u32, step: usize) -> Instance {
    let mut vertices = Vec::new();
    let mut indices = Vec::new();
    for j in 0..=12 {
        for i in 0..=12 {
            let x = (i as f32 - 6.) * 0.1875;
            let y = (j as f32 - 6.) * 0.1875;
            let height = if step == 0 { 0. } else { 0.03 * x * y };
            vertices.push(Vertex { position: [x, y, z + height], color: u32::MAX, normal: [0., 0., 1.], uv: [0.; 2] });
            if i != 0 && j != 0 && (step == 0 || !(i + j * 5 + step).is_multiple_of(7)) {
                let k = (j * 13 + i) as u32;
                indices.extend([k - 14, k - 13, k, k - 14, k, k - 1]);
                if step > 1 && i == 4 {
                    indices.extend([k - 14, k - 13, k]);
                }
            }
        }
    }
    Instance {
        mesh: Mesh::new(vertices, indices).expect("sheet"),
        surface: Surface::default(),
        color,
        transform: IDENTITY,
    }
}

fn compare(scene: Scene, width: usize, height: usize, layered: bool) {
    let mut plain = scene.clone();
    for item in &mut plain.instances {
        let mut v = item.mesh.vertices().to_vec();
        v.push(Vertex { color: 0, ..v[0] });
        item.mesh = Mesh::new(v, item.mesh.indices().to_vec()).expect("ordinary vertices");
    }
    let mut reference = Renderer::default();
    reference.set_lanes(1);
    let expected = reference.draw(&plain, width, height).expect("triangle draw");
    let mut renderer = Renderer::default();
    let scene = Arc::new(scene);
    for lanes in [1, 6] {
        renderer.set_lanes(lanes);
        let actual = renderer.draw_shared(&scene, width, height).expect("shared draw");
        assert!(actual.pixels == expected.pixels, "{width} x {height}, {lanes} lanes");
        assert_eq!(renderer.frame.layers.active(), layered);
    }
}

#[test]
fn holes_duplicate_faces_and_vertices_on_samples() {
    for i in 0..8 {
        let mut near = sheet(0.25, 0xff31_7feb, i);
        near.transform[3][0] = (i as f32 * 8. + 0.375) / 64.;
        near.transform[3][1] = -0.125 / 64.;
        let far = sheet(0.75, 0xff74_ff20, 0);
        let mut scene = Scene { instances: vec![near, far], ..Scene::default() };
        if i % 2 == 0 {
            scene.instances.reverse();
        }
        compare(scene, 128, 128, true);
    }
}

#[test]
fn overlapping_bounds_and_tied_depth_keep_submission_order() {
    for offset in [0., f32::EPSILON, 0.02] {
        let first = sheet(0.5, 0xff31_7feb, 1);
        let second = sheet(0.5 + offset, 0xff74_ff20, 1);
        let mut scene = Scene { instances: vec![first, second], ..Scene::default() };
        compare(scene.clone(), 97, 65, false);
        scene.instances.reverse();
        compare(scene, 97, 65, false);
    }
}

#[test]
fn projected_order_and_partial_bands() {
    for sign in [1., -1.] {
        let mut scene = Scene::default();
        for i in 0..5 {
            let mut object = sheet(0.125 + i as f32 * 0.15, 0xff12_3456 + i * 0x0013_0439, i as usize);
            object.transform[3][0] = 0.3 * i as f32 - 0.6;
            scene.instances.push(object);
        }
        scene.view.view_proj[2] = [0.13, 0.2, sign, 0.3];
        scene.view.view_proj[3][2] = if sign > 0. { 0. } else { 1. };
        compare(scene, 135, 105, true);
    }
}
