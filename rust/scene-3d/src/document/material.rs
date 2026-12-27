use super::*;
use loom_raster_3d::{MaterialPoint, MaterialShader};
use loom_shader_program::{Input, Kind, Machine};
use std::sync::{Arc, Mutex};

pub(super) struct Executor {
    machine: Mutex<Machine<1>>,
    cost: f64,
}

pub(crate) struct MaterialProgram {
    executor: Arc<Executor>,
    args: [V4; 8],
}
impl MaterialProgram {
    pub(super) fn read(r: Record<'_>, programs: &mut shaders::Programs) -> Option<Self> {
        let name = r.text("_0").or_else(|| r.text("name"))?;
        let executor = if let Some(executor) = programs.materials.get(name) {
            executor.clone()
        } else {
            let program = programs.lookup(r.values, name, Kind::Material)?;
            let machine = Machine::<1>::new(&program).ok()?;
            let executor = Arc::new(Executor {
                cost: machine.cost() + 30.,
                machine: Mutex::new(machine),
            });
            programs.materials.insert(name.to_owned(), executor.clone());
            executor
        };
        Some(Self {
            executor,
            args: shaders::arguments(r),
        })
    }
    pub(crate) fn prepare(
        &self,
        model: Matrix,
        view: &loom_raster_3d::View,
        viewport: [usize; 2],
        size: [f32; 2],
        time: f64,
    ) -> Option<Arc<dyn MaterialShader>> {
        let eye = view.eye;
        let [x, y, z] = view.light.towards_sun;
        let local_eye = local_camera(model, eye);
        Some(Arc::new(BoundMaterial {
            executor: self.executor.clone(),
            light: [
                x,
                y,
                z,
                if view.light.projection.is_some() {
                    1.
                } else {
                    0.
                },
            ],
            time: (time % 3600.) as f32,
            viewport: viewport.map(|v| v as f32),
            args: self.args,
            model,
            scale: (viewport[0] as f32 / size[0].max(1.)).min(viewport[1] as f32 / size[1].max(1.)),
            eye,
            local_eye,
        }))
    }
}
fn local_camera(model: Matrix, eye: V) -> V {
    let [a, b, c, position] = model.map(xyz);
    let rows = [cross(b, c), cross(c, a), cross(a, b)];
    let determinant = dot(a, rows[0]);
    if determinant.abs() <= 1e-12 {
        return [0.; 3];
    }
    let offset = sub(eye, position);
    let scale = 1. / determinant;
    rows.map(|r| dot(r.map(|n| n * scale), offset))
}

struct BoundMaterial {
    executor: Arc<Executor>,
    light: V4,
    viewport: [f32; 2],
    time: f32,
    args: [V4; 8],
    model: Matrix,
    scale: f32,
    eye: V,
    local_eye: V,
}
impl std::fmt::Debug for BoundMaterial {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BoundMaterial")
            .field("cost", &self.executor.cost)
            .finish()
    }
}
impl MaterialShader for BoundMaterial {
    fn cost(&self) -> f64 {
        self.executor.cost
    }
    fn shade(&self, p: MaterialPoint) -> V4 {
        let mut machine = self
            .executor
            .machine
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let [x, y, z] = self.eye;
        machine.set(Input::Camera, &[x, y, z, 1.]);
        machine.set(Input::Light, &self.light);
        machine.set(Input::Viewport, &self.viewport);
        machine.set(Input::Time, &[self.time]);
        machine.set(Input::Scale, &[self.scale]);
        machine.set(
            Input::SurfaceModel,
            &std::array::from_fn::<_, 9, _>(|i| self.model[i / 3][i % 3]),
        );
        for (i, arg) in self.args.iter().enumerate() {
            machine.set_argument(i, *arg);
        }
        machine.set(Input::SurfaceWorld, &p.world);
        machine.set(Input::SurfaceNormal, &unit(p.normal));
        machine.set(Input::SurfaceColor, &p.color);
        machine.set(Input::SurfaceView, &unit(sub(self.eye, p.world)));
        machine.set(Input::SurfaceScreen, &p.screen);
        machine.set(Input::SurfaceLocal, &p.local);
        machine.set(Input::SurfaceLocalNormal, &unit(p.local_normal));
        machine.set(Input::SurfaceLocalView, &unit(sub(self.local_eye, p.local)));
        machine.run(1).map(|c| c[0])
    }
}

#[test]
fn local_camera_removes_translation_before_inverting_the_axes() {
    let model = [
        [0., 2., 0., 0.],
        [-3., 0., 0., 0.],
        [0., 0., 4., 0.],
        [5., 6., 7., 1.],
    ];
    assert_eq!(local_camera(model, [2., 10., 19.]), [2., 1., 3.]);
    let mut singular = model;
    singular[2] = singular[1];
    assert_eq!(local_camera(singular, [2., 10., 19.]), [0.; 3]);
}
