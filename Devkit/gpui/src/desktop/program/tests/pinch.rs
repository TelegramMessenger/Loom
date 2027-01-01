use super::*;

struct Dismisses(Heard);

impl Program for Dismisses {
    fn event(&mut self, _: &Page, name: &str, args: &[Input<'_>]) {
        self.0.borrow_mut().push(format!("{name}{}", shown(args)));
        if matches!(args.first(), Some(Input::Bool(true))) {
            assert!(super::super::running().unwrap().handle("dismiss", &[]));
        }
    }

    fn call(&mut self, _: &Page, _: Call, _: &str, _: &[Input<'_>]) {}
}

#[test]
fn finishing_a_pinch_can_dismiss_its_own_screen() {
    let outer = r#"
        state shows = true
        on dismiss { shows = false }
        VStack { if shows { Media("child").frame(width: 100, height: 100) } }
    "#;
    let child = r#"Rect().fillWidth().fillHeight().onMagnify { emit("pinch", ended, cancelled) }"#;
    let heard = Heard::default();
    let (_, _) = film(outer, [100., 100.], |index, page| {
        match index {
            0 => {
                let bytes = loom_compiler::compile(child, &Options {
                    trust: loom_compiler::Trust::App, prelude: None, libraries: &Libraries::standard(), resolver: None, source_id: None, lints: false, pixels: false,
                }).unwrap().document.encoded().unwrap();
                let environment = Environment::new(&[], &[]).unwrap();
                let document = Within { bytes: &bytes, trust: Trust::App, state: &[], functions: &[], environment, passes_through: false };
                page.embed("child", document, Dismisses(heard.clone())).unwrap();
            }
            1 => {
                page.pinch(false, 0, [10., 20.], 0.);
                page.pinch(false, 2, [30., 40.], 0.);
            }
            2 => page.pinch(false, 0, [10., 20.], 0.),
            _ => return false,
        }
        true
    });
    assert_eq!(heard.take(), ["pinch Bool(false) Bool(false)", "pinch Bool(true) Bool(false)"]);
}
