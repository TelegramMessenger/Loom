use super::*;
use gpui::{
    AnyWindowHandle, AppContext, Context, IntoElement, Render, Styled, TestAppContext, canvas, size,
};
use std::rc::Rc;

struct Page {
    fixture: Fixture,
    renderer: Presenter,
    damage: Vec<Damage>,
}

struct ProofWindow(Rc<RefCell<Page>>);

impl Render for ProofWindow {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        let page = self.0.clone();
        canvas(
            |_, _, _| (),
            move |_, _, window, app| {
                let mut state = page.borrow_mut();
                let Page {
                    fixture,
                    renderer,
                    damage,
                } = &mut *state;
                text::install(window.text_system().clone());
                fixture.prepare_resources().unwrap();
                let surface = Surface {
                    effects: false,
                    ..window_surface(window)
                };
                let revision = Revision {
                    session: 1,
                    display: 1,
                    resources: 1,
                };
                let result = renderer
                    .present(window, app, surface, revision, fixture.list())
                    .unwrap();
                if result == Damage::None {
                    renderer.paint(window, app);
                }
                damage.push(result);
            },
        )
        .size_full()
    }
}

pub(super) fn capture(source: &str, scale: f32) -> image::RgbaImage {
    let fonts = gpui_platform::current_text_system();
    text::install_platform(fonts.clone());
    let mut cx = TestAppContext::builder()
        .with_text_system(fonts)
        .with_renderer_factory(gpui_platform::current_headless_renderer)
        .build();
    cx.update(crate::desktop::window::load_fonts);
    let page = Rc::new(RefCell::new(Page {
        fixture: Fixture::read_at(source, f64::from(scale)),
        renderer: Presenter::default(),
        damage: Vec::new(),
    }));
    let state = page.clone();
    let window: AnyWindowHandle = cx
        .open_headless_window(size(px(96.), px(72.)), move |_, app| {
            app.new(|_| ProofWindow(state))
        })
        .unwrap()
        .into();
    cx.platform()
        .window(window)
        .unwrap()
        .simulate_scale_factor_change(scale);
    let mut pixels = Vec::new();
    for _ in 0..2 {
        let image = cx
            .update_window(window, |_, win, app| {
                win.refresh();
                win.draw(app).clear(app);
                win.render_to_image().unwrap()
            })
            .unwrap();
        let dimensions = image.size();
        let mut bytes = image.into_bytes();
        for pixel in bytes.chunks_exact_mut(4) {
            pixel.swap(0, 2);
        }
        pixels.push(
            image::RgbaImage::from_raw(
                dimensions.width.0 as u32,
                dimensions.height.0 as u32,
                bytes,
            )
            .unwrap(),
        );
    }
    assert_eq!(page.borrow().damage.last(), Some(&Damage::None));
    assert_eq!(pixels[0].as_raw(), pixels[1].as_raw());
    pixels.pop().unwrap()
}
