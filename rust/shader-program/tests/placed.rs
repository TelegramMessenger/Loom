use loom_shader_program::*;

fn machine(kind: Kind, expr: Expr) -> Machine<8> {
    Machine::new(&Program {
        kind,
        globals: vec![],
        global_values: vec![],
        functions: vec![Function {
            parameters: 0,
            locals: vec![],
            returns: kind.returns(),
            body: vec![Stmt::Result(Some(expr))],
        }],
    })
    .unwrap()
}

fn placer() -> Machine<8> {
    machine(
        Kind::Place,
        Expr::Construct(Type::matrix(4), (0..4).map(|i| Expr::Argument(Box::new(Expr::Int(i)))).collect()),
    )
}

#[test]
fn clipping_limits_and_state_restoration() {
    assert!(Coverage::<8>::new(16385, 1, [1.; 2]).is_none());
    assert!(Coverage::<8>::new(1, 1, [f32::from_bits(1), 1.]).is_none());
    assert!(Coverage::<8>::new(1, 1, [f32::INFINITY, 1.]).is_none());
    assert!(PlacedLayer::new(0, 1).is_none());
    assert!(PlacedLayer::new(1, 16385).is_none());
    let mut p = placer();
    p.set_argument(0, [7., 9., 3., 0.1]);
    let saved = p.place().unwrap();
    let mut coverage = Coverage::new(128, 64, [128., 64.]).unwrap();
    let mut args = [[0.; 4]; 8];
    args[0] = [-24., 32., 64., 0.];
    args[3][0] = 1.;
    assert!(!coverage.add(&mut p, 1, 0., &args[..7]));
    assert!(!coverage.add(&mut p, usize::MAX, 0., &args));
    assert!(coverage.add(&mut p, 2, 0., &args));
    assert!(!coverage.add(&mut p, 1, 0., &args));
    assert_eq!(p.place().unwrap(), saved);
    args[0][0] = -24.5;
    let mut coverage = Coverage::new(128, 64, [128., 64.]).unwrap();
    assert!(coverage.add(&mut p, 2, 0., &args));
    assert!(!coverage.add(&mut p, 1, 0., &args));
    assert_eq!(p.place().unwrap(), saved);
    args[0][0] = -300.;
    let mut coverage = Coverage::new(128, 64, [128., 64.]).unwrap();
    assert!(coverage.add(&mut p, 512, 0., &args));
    assert!(!coverage.add(&mut p, 1, 0., &args));
    assert_eq!(p.place().unwrap(), saved);
}

#[test]
fn clipped_tile_and_blend_order() {
    let mut layer = PlacedLayer::new(65, 33).unwrap();
    let mut p = placer();
    let mut f = machine(Kind::Instance, Expr::Input(Input::InstanceArgs));
    let mut arguments = [[0.; 4]; 8];
    arguments[0] = [64.5, 32.5, 1., 0.];
    arguments[3][0] = 1.;
    for color in [[0.; 4], [0.5, 0., 0., 0.5], [0., 0., 0.5, 0.5]] {
        arguments[1] = color;
        let batch = Placement { width: 65, height: 33, size: [65., 33.], time: 0., arguments: &arguments, count: 1 };
        batch.draw(&mut f, &mut p, Target::Layer(&mut layer), &mut |_, _, _| [0.; 4]);
        assert_eq!(layer.allocated_pixels(), usize::from(color != [0.; 4]));
    }
    let mut seen = vec![];
    layer.for_each_pixel(|at, pixel| seen.push((at, pixel)));
    assert_eq!(seen, [(2144, [0.25, 0., 0.5, 0.75])]);
}

#[test]
fn quad_requires_complete_finite_record() {
    let mut packed = [1.; 40];
    packed[24] = 2.;
    assert_eq!(Quad::unpack(&packed, 1).unwrap().size, [2., 2.]);
    assert!(Quad::unpack(&packed, usize::MAX).is_none());
    assert!(Quad::unpack(&packed[..39], 1).is_none());
    packed[39] = f32::NAN;
    assert!(Quad::unpack(&packed, 1).is_none());
}

#[test]
fn layer_budget_charges_the_whole_tile_only_once() {
    let mut p = placer();
    let mut f = machine(Kind::Instance, Expr::Input(Input::InstanceArgs));
    let mut layer = PlacedLayer::new(65, 33).unwrap();
    let mut arguments = [[0.; 4]; 8];
    arguments[0] = [64.5, 32.5, 1., 0.];
    arguments[1] = [1.; 4];
    arguments[3][0] = 1.;
    let mut c = Coverage::for_draw(65, 33, [65., 33.], 100).unwrap();
    assert!(c.limit_layer(&layer, 1));
    assert!(c.add(&mut p, 2, 0., &arguments));
    let job = Placement { width: 65, height: 33, size: [65., 33.], time: 0., arguments: &arguments, count: 1 };
    job.draw(&mut f, &mut p, Target::Layer(&mut layer), &mut |_, _, _| [0.; 4]);
    assert_eq!(layer.allocated_pixels(), 1);
    let mut next = Coverage::for_draw(65, 33, [65., 33.], 100).unwrap();
    assert!(next.limit_layer(&layer, 1024));
    assert!(next.add(&mut p, 1, 0., &arguments));
    arguments[0] = [12.5, 12.5, 1., 0.];
    assert!(!next.add(&mut p, 1, 0., &arguments));
    assert_eq!(layer.allocated_pixels(), 1);
}
