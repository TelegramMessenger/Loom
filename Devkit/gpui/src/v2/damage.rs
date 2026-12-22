use super::frame::{floats, scalar, word};
use gpui::{Bounds, DevicePixels, point, size};
use tiny_skia::{Rect as SkiaRect, Transform};

pub(super) const MARGIN_PX: i32 = 2;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Damage {
    None,
    Rect(Bounds<DevicePixels>),
    Full,
}

#[derive(Clone, Copy)]
struct Span<'a> {
    op: u32,
    raw: &'a [u8],
    payload: &'a [u8],
}

fn spans<'a>(mut body: &'a [u8]) -> Option<Vec<Span<'a>>> {
    let mut out = Vec::new();
    while !body.is_empty() {
        if body.len() < 8 {
            return None;
        }
        let op = word(body, 0);
        let len = word(body, 4) as usize;
        let raw = body.get(..len)?;
        let payload = raw.get(8..)?;
        out.push(Span { op, raw, payload });
        body = &body[len..];
    }
    Some(out)
}

fn is_resource_op(op: u32) -> bool {
    matches!(op, 13 | 14 | 15 | 16)
}

fn transform_rect(r: [f32; 4], m: Transform) -> Option<[f32; 4]> {
    let [x, y, w, h] = r;
    if w <= 0. || h <= 0. {
        return None;
    }
    let tr = SkiaRect::from_xywh(x, y, w, h)?.transform(m)?;
    Some([tr.left(), tr.top(), tr.width(), tr.height()])
}

fn intersect_rect(a: [f32; 4], b: [f32; 4]) -> Option<[f32; 4]> {
    let l = a[0].max(b[0]);
    let t = a[1].max(b[1]);
    let r = (a[0] + a[2]).min(b[0] + b[2]);
    let bt = (a[1] + a[3]).min(b[1] + b[3]);
    if r <= l || bt <= t {
        None
    } else {
        Some([l, t, r - l, bt - t])
    }
}

fn union_rect(a: Option<[f32; 4]>, b: [f32; 4]) -> [f32; 4] {
    match a {
        None => b,
        Some(prev) => {
            let l = prev[0].min(b[0]);
            let t = prev[1].min(b[1]);
            let r = (prev[0] + prev[2]).max(b[0] + b[2]);
            let bt = (prev[1] + prev[3]).max(b[1] + b[3]);
            [l, t, r - l, bt - t]
        }
    }
}

fn local_bounds(span: Span<'_>) -> Option<[f32; 4]> {
    let p = span.payload;
    match span.op {
        3 if p.len() >= 64 => {
            let mut r = floats::<4>(p, 0);
            if word(p, 60) & 255 != 0 {
                let [dx, dy, blur, spread] = floats::<4>(p, 44);
                let pad = spread.max(0.) + 3. * blur.max(0.);
                let s = [r[0] + dx - pad, r[1] + dy - pad, r[2] + 2. * pad, r[3] + 2. * pad];
                r = union_rect(Some(r), s);
            }
            Some(r)
        }
        4 | 64 | 65 if p.len() >= 16 => Some(floats::<4>(p, 0)),
        5 if p.len() >= 32 => Some(floats::<4>(p, 16)),
        _ => None,
    }
}

fn span_world_bounds(items: &[Span<'_>], viewport: [f32; 4], scale: f32) -> Vec<Option<[f32; 4]>> {
    let mut out = Vec::with_capacity(items.len());
    let mut transforms = vec![Transform::from_scale(scale, scale)];
    let mut clips = vec![viewport];
    let mut group_starts: Vec<usize> = Vec::new();
    let mut group_bounds: Vec<Option<[f32; 4]>> = Vec::new();

    for (idx, &span) in items.iter().enumerate() {
        let m = *transforms.last().unwrap();
        let clip = *clips.last().unwrap();
        match span.op {
            7 if span.payload.len() >= 32 => {
                let next_clip = transform_rect(floats::<4>(span.payload, 0), m)
                    .and_then(|r| intersect_rect(clip, r))
                    .unwrap_or([0., 0., 0., 0.]);
                clips.push(next_clip);
                group_starts.push(idx);
                group_bounds.push(None);
                out.push(Some(next_clip));
            }
            8 => {
                clips.pop();
                let gb = group_bounds.pop().flatten();
                if let Some(start) = group_starts.pop() {
                    out[start] = gb;
                    if let Some(parent) = group_bounds.last_mut()
                        && let Some(b) = gb
                    {
                        *parent = Some(union_rect(*parent, b));
                    }
                }
                out.push(gb);
            }
            9 | 66 => {
                group_starts.push(idx);
                group_bounds.push(None);
                out.push(None);
            }
            10 | 68 => {
                let gb = group_bounds.pop().flatten();
                if let Some(start) = group_starts.pop() {
                    out[start] = gb;
                    if let Some(parent) = group_bounds.last_mut()
                        && let Some(b) = gb
                    {
                        *parent = Some(union_rect(*parent, b));
                    }
                }
                out.push(gb);
            }
            11 if span.payload.len() >= 24 => {
                let [a, b, c, d, x, y] = floats::<6>(span.payload, 0);
                transforms.push(m.pre_concat(Transform::from_row(a, b, c, d, x, y)));
                group_starts.push(idx);
                group_bounds.push(None);
                out.push(None);
            }
            12 => {
                transforms.pop();
                let gb = group_bounds.pop().flatten();
                if let Some(start) = group_starts.pop() {
                    out[start] = gb;
                    if let Some(parent) = group_bounds.last_mut()
                        && let Some(b) = gb
                    {
                        *parent = Some(union_rect(*parent, b));
                    }
                }
                out.push(gb);
            }
            67 => {
                out.push(group_bounds.last().copied().flatten());
            }
            6 => {
                let b = Some(clip);
                if let Some(parent) = group_bounds.last_mut() {
                    *parent = Some(union_rect(*parent, clip));
                }
                out.push(b);
            }
            _ => {
                let b = local_bounds(span)
                    .and_then(|r| transform_rect(r, m))
                    .and_then(|r| intersect_rect(clip, r));
                if let Some(rect) = b
                    && let Some(parent) = group_bounds.last_mut()
                {
                    *parent = Some(union_rect(*parent, rect));
                }
                out.push(b);
            }
        }
    }
    let _ = scalar;
    out
}

fn to_device_rect(r: [f32; 4], width: i32, height: i32) -> Option<Bounds<DevicePixels>> {
    let l = (r[0].floor() as i32 - MARGIN_PX).max(0).min(width);
    let t = (r[1].floor() as i32 - MARGIN_PX).max(0).min(height);
    let right = ((r[0] + r[2]).ceil() as i32 + MARGIN_PX).max(0).min(width);
    let bottom = ((r[1] + r[3]).ceil() as i32 + MARGIN_PX).max(0).min(height);
    if right <= l || bottom <= t {
        return None;
    }
    Some(Bounds {
        origin: point(DevicePixels(l), DevicePixels(t)),
        size: size(DevicePixels(right - l), DevicePixels(bottom - t)),
    })
}

pub(super) fn diff(
    prev_body: &[u8],
    curr_body: &[u8],
    width: i32,
    height: i32,
    scale: f32,
) -> Damage {
    if prev_body == curr_body {
        return Damage::None;
    }
    if width <= 0 || height <= 0 || !scale.is_finite() || scale <= 0. {
        return Damage::Full;
    }
    let (Some(prev), Some(curr)) = (spans(prev_body), spans(curr_body)) else {
        return Damage::Full;
    };
    if prev.iter().any(|s| is_resource_op(s.op)) || curr.iter().any(|s| is_resource_op(s.op)) {
        return Damage::Full;
    }
    let vp = [0., 0., width as f32, height as f32];
    let prev_bounds = span_world_bounds(&prev, vp, scale);
    let curr_bounds = span_world_bounds(&curr, vp, scale);

    let mut prefix = 0usize;
    let min_len = prev.len().min(curr.len());
    while prefix < min_len && prev[prefix].raw == curr[prefix].raw {
        prefix += 1;
    }

    let mut suffix = 0usize;
    while suffix < min_len - prefix
        && prev[prev.len() - 1 - suffix].raw == curr[curr.len() - 1 - suffix].raw
    {
        suffix += 1;
    }

    let mut dirty: Option<[f32; 4]> = None;
    for i in prefix..(prev.len() - suffix) {
        if prev[i].op == 7 || prev[i].op == 9 || prev[i].op == 11 || prev[i].op == 66 {
            let Some(b) = prev_bounds[i] else {
                return Damage::Full;
            };
            dirty = Some(union_rect(dirty, b));
        } else if let Some(b) = prev_bounds[i] {
            dirty = Some(union_rect(dirty, b));
        }
    }
    for i in prefix..(curr.len() - suffix) {
        if curr[i].op == 7 || curr[i].op == 9 || curr[i].op == 11 || curr[i].op == 66 {
            let Some(b) = curr_bounds[i] else {
                return Damage::Full;
            };
            dirty = Some(union_rect(dirty, b));
        } else if let Some(b) = curr_bounds[i] {
            dirty = Some(union_rect(dirty, b));
        }
    }

    let Some(rect) = dirty.and_then(|r| to_device_rect(r, width, height)) else {
        return Damage::None;
    };
    let area = rect.size.width.0 as u64 * rect.size.height.0 as u64;
    let vp_area = width as u64 * height as u64;
    if area * 2 >= vp_area {
        Damage::Full
    } else {
        Damage::Rect(rect)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn enc(op: u32, payload: &[u32]) -> Vec<u8> {
        let len = 8 + payload.len() as u32 * 4;
        let mut out = Vec::with_capacity(len as usize);
        out.extend_from_slice(&op.to_le_bytes());
        out.extend_from_slice(&len.to_le_bytes());
        for w in payload {
            out.extend_from_slice(&w.to_le_bytes());
        }
        out
    }

    fn quad(x: f32, y: f32, w: f32, h: f32, color: u32) -> Vec<u8> {
        enc(
            3,
            &[
                x.to_bits(),
                y.to_bits(),
                w.to_bits(),
                h.to_bits(),
                0,
                0,
                0,
                0,
                color,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
            ],
        )
    }

    fn shadow_quad(x: f32, y: f32, w: f32, h: f32, dx: f32, dy: f32, blur: f32, spread: f32) -> Vec<u8> {
        enc(
            3,
            &[
                x.to_bits(),
                y.to_bits(),
                w.to_bits(),
                h.to_bits(),
                0,
                0,
                0,
                0,
                0xffffffff,
                0,
                0,
                dx.to_bits(),
                dy.to_bits(),
                blur.to_bits(),
                spread.to_bits(),
                0x00000080,
            ],
        )
    }

    fn concat(parts: &[Vec<u8>]) -> Vec<u8> {
        let mut out = Vec::new();
        for p in parts {
            out.extend_from_slice(p);
        }
        out
    }

    #[test]
    fn identical_frame_returns_none() {
        let body = quad(10., 10., 11., 11., 0xff0000ff);
        assert_eq!(diff(&body, &body, 2160, 1600, 2.), Damage::None);
    }

    #[test]
    fn moving_spinner_returns_union_with_two_px_margin() {
        let bg = quad(0., 0., 1080., 800., 0x18222cff);
        let prev = concat(&[bg.clone(), quad(100., 20., 11., 11., 0xffffffff)]);
        let curr = concat(&[bg, quad(104., 20., 11., 11., 0xffffffff)]);
        assert_eq!(
            diff(&prev, &curr, 2160, 1600, 2.),
            Damage::Rect(Bounds {
                origin: point(DevicePixels(198), DevicePixels(38)),
                size: size(DevicePixels(34), DevicePixels(26)),
            })
        );
    }

    #[test]
    fn appearing_and_disappearing_items() {
        let bg = quad(0., 0., 500., 500., 0x000000ff);
        let item = quad(50., 60., 20., 30., 0xff00ffff);
        let with_item = concat(&[bg.clone(), item]);
        let expected = Damage::Rect(Bounds {
            origin: point(DevicePixels(48), DevicePixels(58)),
            size: size(DevicePixels(24), DevicePixels(34)),
        });
        assert_eq!(diff(&bg, &with_item, 500, 500, 1.), expected);
        assert_eq!(diff(&with_item, &bg, 500, 500, 1.), expected);
    }

    #[test]
    fn clipped_item_stays_within_clip_bounds() {
        let clip_push = enc(
            7,
            &[
                100f32.to_bits(),
                100f32.to_bits(),
                40f32.to_bits(),
                40f32.to_bits(),
                0,
                0,
                0,
                0,
            ],
        );
        let clip_pop = enc(8, &[]);
        let prev = concat(&[clip_push.clone(), quad(80., 80., 100., 100., 0xff0000ff), clip_pop.clone()]);
        let curr = concat(&[clip_push, quad(80., 80., 100., 100., 0x00ff00ff), clip_pop]);
        assert_eq!(
            diff(&prev, &curr, 500, 500, 1.),
            Damage::Rect(Bounds {
                origin: point(DevicePixels(98), DevicePixels(98)),
                size: size(DevicePixels(44), DevicePixels(44)),
            })
        );
    }

    #[test]
    fn shadow_bounds_expand_damage() {
        let prev = shadow_quad(100., 100., 20., 20., 2., 4., 5., 1.);
        let curr = shadow_quad(100., 100., 20., 20., 2., 4., 5., 2.);
        let Damage::Rect(rect) = diff(&prev, &curr, 500, 500, 1.) else {
            panic!("expected rect damage");
        };
        assert!(rect.origin.x.0 <= 84);
        assert!(rect.origin.y.0 <= 86);
        assert!(rect.size.width.0 >= 58);
        assert!(rect.size.height.0 >= 58);
    }

    #[test]
    fn resource_upload_and_large_damage_fall_back_to_full() {
        let base = quad(0., 0., 100., 100., 0xffffffff);
        let upload = enc(14, &[1, 0, 1, 0]);
        assert_eq!(diff(&base, &concat(&[upload, base.clone()]), 500, 500, 1.), Damage::Full);
        let big = quad(0., 0., 400., 400., 0xff0000ff);
        assert_eq!(diff(&base, &big, 500, 500, 1.), Damage::Full);
    }
}
