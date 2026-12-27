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
        time: f64,
    ) -> Option<Arc<dyn MaterialShader>> {
        let eye = view.eye;
        let [x, y, z] = view.light.towards_sun;
        let back = inverse(model).unwrap_or(IDENTITY);
        let local_eye = xyz(transform(back, [eye[0], eye[1], eye[2], 1.]));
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
            back,
            eye,
            local_eye,
        }))
    }
}
struct BoundMaterial {
    executor: Arc<Executor>,
    light: V4,
    viewport: [f32; 2],
    time: f32,
    args: [V4; 8],
    model: Matrix,
    back: Matrix,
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
        machine.set(Input::Scale, &[1.]);
        machine.set(
            Input::SurfaceModel,
            &std::array::from_fn::<_, 9, _>(|i| self.model[i / 3][i % 3]),
        );
        for (i, arg) in self.args.iter().enumerate() {
            machine.set_argument(i, *arg);
        }
        let [x, y, z] = p.world;
        let local = xyz(transform(self.back, [x, y, z, 1.]));
        let local_normal = std::array::from_fn(|i| dot(xyz(self.model[i]), p.normal));
        machine.set(Input::SurfaceWorld, &p.world);
        machine.set(Input::SurfaceNormal, &unit(p.normal));
        machine.set(Input::SurfaceColor, &p.color);
        machine.set(Input::SurfaceView, &unit(sub(self.eye, p.world)));
        machine.set(Input::SurfaceScreen, &p.screen);
        machine.set(Input::SurfaceLocal, &local);
        machine.set(Input::SurfaceLocalNormal, &unit(local_normal));
        machine.set(Input::SurfaceLocalView, &unit(sub(self.local_eye, local)));
        machine.run(1).map(|c| c[0])
    }
}
