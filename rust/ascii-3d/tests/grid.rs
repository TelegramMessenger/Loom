use loom_ascii_3d::{Config, Frame, Grid, MAX_FINE_RECTS};

#[test]
fn clamp_numeric_settings_and_keep_fog_ordered() {
    let c = Config {
        cell: [1., 100.],
        stars: 1.,
        exposure: f32::NAN,
        levels: 255,
        fog: Some([20., 10.]),
        palette: &[7; 20],
        outline: 1.5,
        ..Config::default()
    }
    .normalized();
    assert_eq!(c.cell, [4., 48.]);
    assert_eq!(c.stars, 0.25);
    assert_eq!(c.exposure, 1.);
    assert_eq!(c.levels, 64);
    assert!(c.animates_without_nodes());
    assert_eq!(c.fog, Some([20., 20.01]));
    assert_eq!(c.palette.len(), 16);
    assert_eq!(c.outline, 1.);
}

#[test]
fn desktop_limits_allow_tall_and_small_cells() {
    let mut config = Config::default();
    assert_eq!(Grid::desktop([16384; 2], 1., &config, 1 << 18), None);
    assert_eq!(Grid::desktop([usize::MAX; 2], 1., &config, usize::MAX), None);
    assert_eq!(Grid::desktop([128; 2], f32::NAN, &config, usize::MAX), None);
    assert!(Frame { cols: usize::MAX, rows: usize::MAX, ..Frame::default() }.validate().is_err());
    for (size, scale, cell, budget) in
        [([2048, 2048], 0.01, [6., 10.], 4 << 20), ([2000, 2048], 0.5, [4., 16.], (24 << 20) - 2000 * 2048 * 4)]
    {
        config.cell = cell;
        let grid = Grid::desktop(size, scale, &config, budget).expect("fits budget");
        assert!(grid.scene[0] * grid.scene[1] * 26 + grid.size[0] * grid.size[1] * 8 <= budget);
        for (i, dim) in size.into_iter().enumerate() {
            assert!(grid.scene[i] >= grid.size[i]);
            assert!(grid.cell[i] * grid.size[i] >= dim);
        }
    }
}

#[test]
fn fine_rects_obey_the_height_area_and_count_caps() {
    let grid = Grid { cell: [8, 8], size: [256, 64], scene: [512, 512] };
    let mut inputs = [[0., 0., 0.02, 0.1]; 36];
    inputs[0] = [0., 0., f32::INFINITY, 0.1];
    inputs[1] = [0., 0., 1., 0.5];
    inputs[2] = [0., 0., 1., 0.4];
    let mut rects = [[0.; 4]; MAX_FINE_RECTS];
    assert_eq!(grid.fine_rects([2048, 512], &inputs, &mut rects), 8);
    assert_eq!(rects, [[0., 0., 7., 8.]; 8]);
}

#[test]
fn lower_bounds_replace_negative_zero() {
    let c =
        Config { glow: -0., hue_shift: -0., fog: Some([-0., -0.]), aerial_range: Some([-0., 0.]), ..Config::default() }
            .normalized();
    assert_eq!(c.glow.to_bits(), 0);
    assert_eq!(c.hue_shift.to_bits(), 0);
    assert_eq!(c.fog.expect("fog")[0].to_bits(), 0);
    assert_eq!(c.aerial_range.expect("aerial")[0].to_bits(), 0);
}
