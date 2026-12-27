pub(super) fn sticker(name: &str, seconds: f64) -> Option<(u32, u32, Vec<u8>)> {
    let (kind, number) = name.split_once(':')?;
    if !matches!(kind, "emoji" | "sticker") {
        return None;
    }
    let number = number.parse::<u32>().ok()?;
    let set = number % 12;
    let frame = (number % 60 + ((seconds * 60.) % 60.) as u32) % 60;
    Some((152, 152, bitmap(set, frame)))
}

fn bitmap(set: u32, frame: u32) -> Vec<u8> {
    let angle = f64::from(frame) / 60. * 2. * std::f64::consts::PI;
    let turn = -angle.sin() * 0.4;
    let hue = f64::from(set) / 12. * 6.;
    let color = [0., 4., 2.].map(|offset| {
        let k = (hue + offset) % 6.;
        0.95 * (1. - 0.7 * (1. - ((k - 3.).abs() - 1.).clamp(0., 1.)))
    });
    let mut rgba = vec![0; 152 * 152 * 4];
    let (s, c) = turn.sin_cos();
    let mut part = |x: f64, y: f64, width: f64, height: f64, ink: [f64; 3]| {
        let cx = 76. + x * c + y * s;
        let cy = 76. + x * s - y * c;
        let reach = width.max(height) / 2.;
        let [r, g, b] = ink.map(|v| (v * 255.) as u8);
        for row in (cy - reach) as usize..=((cy + reach) as usize).min(151) {
            for col in (cx - reach) as usize..=((cx + reach) as usize).min(151) {
                let dx = col as f64 + 0.5 - cx;
                let dy = row as f64 + 0.5 - cy;
                let u = (dx * c + dy * s) / (width / 2.);
                let v = (dy * c - dx * s) / (height / 2.);
                if u * u + v * v <= 1. {
                    let at = (row * 152 + col) * 4;
                    rgba[at..at + 4].copy_from_slice(&[r, g, b, 255]);
                }
            }
        }
    };
    part(0., -6. + (angle * 2.).sin().abs() * 14., 116., 104., color);
    part(-23., 13., 14., 18., [0.1; 3]);
    part(23., 13., 14., 18., [0.1; 3]);
    rgba
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn desktop_sticker_clock_and_palette() {
        for (name, time, opaque, center) in [
            ("sticker:0", 0., 9480, [242, 72, 72, 255]),
            ("emoji:0", 1. / 60., 9481, [242, 72, 72, 255]),
            ("sticker:0", 1.4, 9471, [242, 72, 72, 255]),
            ("emoji:59", 0., 9481, [242, 72, 157, 255]),
        ] {
            let (width, height, bytes) = sticker(name, time).unwrap();
            assert_eq!((width, height), (152, 152));
            assert_eq!(bytes.chunks_exact(4).filter(|p| p[3] == 255).count(), opaque);
            let offset = (76 * 152 + 76) * 4;
            assert_eq!(bytes[offset..offset + 4], center);
        }
        assert!(sticker("emoji:-1", 0.).is_none());
        assert!(sticker("photo:1", 0.).is_none());
        assert!(sticker("sticker:1:x", 0.).is_none());
    }
}
