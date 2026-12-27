use crate::{
    Frame,
    geometry::Affine,
    list::{Error, frame_ok},
    picture::PictureBitmap,
};
use loom_pixels::{Area, Canvas, Look, Place, Round, round_coverage};
pub use loom_pixels::{Cap, Element, Gradient, Join, Pen, Spread};

#[derive(Clone, Copy)]
pub struct CornerClip {
    pub frame: Frame,
    pub radius: f64,
    pub corners: [bool; 4],
}

impl CornerClip {
    fn round(self, unit: f64) -> Result<Round, Error> {
        let f = self.frame;
        if !frame_ok(f) || !self.radius.is_finite() {
            return Err(Error::Geometry);
        }
        Ok(Round {
            middle: [f.x + f.width / 2., f.y + f.height / 2.],
            size: [f.width, f.height],
            radius: self.radius,
            corners: self.corners,
            unit,
        })
    }
}

pub struct PictureLayer(Canvas);

impl PictureLayer {
    pub fn covering(frame: Frame) -> Result<Self, Error> {
        if !frame_ok(frame) {
            return Err(Error::Geometry);
        }
        let x = frame.x.floor();
        let y = frame.y.floor();
        let width = (frame.x + frame.width).ceil() - x;
        let height = (frame.y + frame.height).ceil() - y;
        if x.abs() >= 1e9
            || y.abs() >= 1e9
            || !(1. ..=8192.).contains(&width)
            || !(1. ..=8192.).contains(&height)
            || width * height > (16 << 20) as f64
        {
            return Err(Error::Limit);
        }
        Canvas::new(x as i64, y as i64, width as usize, height as usize)
            .map(Self)
            .ok_or(Error::Limit)
    }

    pub fn bgra(&self) -> &[u8] {
        self.0.bytes()
    }

    pub fn area(&self) -> &Area {
        self.0.whole()
    }

    pub fn empty(&self) -> Self {
        Self(self.0.empty())
    }

    fn covered(&self, bounds: Frame) -> Area {
        let whole = self.area();
        let axis = |first: f64, extent: f64, range: &std::ops::Range<i64>| {
            let lo = (first.floor() as i64).clamp(range.start, range.end);
            lo..(((first + extent).ceil() as i64).clamp(lo, range.end))
        };
        Area {
            columns: axis(bounds.x, bounds.width, &whole.columns),
            rows: axis(bounds.y, bounds.height, &whole.rows),
        }
    }

    pub fn draw_image(
        &mut self,
        image: &PictureBitmap,
        frame: Frame,
        transform: Affine,
        nearest: bool,
        tint: Option<u32>,
        clip: Option<CornerClip>,
    ) -> Result<(), Error> {
        let tint = tint.map(|rgba| {
            let [r, g, b, a] = rgba.to_be_bytes().map(|v| f32::from(v) / 255.);
            [b * a, g * a, r * a, a]
        });
        self.draw_tinted(image, frame, transform, nearest, tint, clip)
    }

    pub fn draw_tinted(
        &mut self,
        image: &PictureBitmap,
        frame: Frame,
        transform: Affine,
        nearest: bool,
        tint: Option<[f32; 4]>,
        clip: Option<CornerClip>,
    ) -> Result<(), Error> {
        if !frame_ok(frame) || !transform.is_finite() {
            return Err(Error::Geometry);
        }
        let Some((inverse, unit)) = device_inverse(transform) else {
            return Ok(());
        };
        let area = self.covered(transform.bounds(frame));
        if area.columns.is_empty() || area.rows.is_empty() {
            return Ok(());
        }
        let inside = CornerClip {
            frame,
            radius: 0.,
            corners: [false; 4],
        }
        .round(unit)?;
        let clip = clip.map(|c| c.round(unit)).transpose()?;
        let look = Look {
            image: image.image(),
            corner: [frame.x, frame.y],
            size: [frame.width, frame.height],
            is_nearest: nearest,
            tint,
        };
        self.0
            .draw_image(&look, &area, &inverse, &inside, clip.as_ref());
        Ok(())
    }

    pub fn draw_gradient(
        &mut self,
        gradient: &Gradient<'_>,
        clip: CornerClip,
        transform: Affine,
    ) -> Result<(), Error> {
        let f = Frame {
            x: 0.,
            y: 0.,
            width: gradient.size[0],
            height: gradient.size[1],
        };
        if !transform.is_finite() || !frame_ok(f) {
            return Err(Error::Geometry);
        }
        let Some((inverse, unit)) = device_inverse(transform) else {
            return Ok(());
        };
        let area = self.covered(transform.bounds(f));
        self.0
            .draw_gradient(gradient, &area, &inverse, &clip.round(unit)?);
        Ok(())
    }

    pub fn draw_path(
        &mut self,
        elements: &[Element],
        transform: Affine,
        fill: [f32; 4],
        even_odd: bool,
        stroke: [f32; 4],
        pen: &Pen,
        kept: std::ops::Range<f64>,
    ) -> Result<(), Error> {
        if !transform.is_finite() {
            return Err(Error::Geometry);
        }
        let t = transform;
        let place = Place {
            a: t.a,
            b: t.b,
            c: t.c,
            d: t.d,
            tx: t.tx,
            ty: t.ty,
        };
        let unit = (t.a * t.d - t.b * t.c).abs().sqrt();
        self.0.fill_path(elements, fill, even_odd, &place, unit);
        self.0
            .stroke_path(elements, stroke, pen, kept, &place, unit);
        Ok(())
    }

    pub fn keep_corners(&mut self, clip: CornerClip, transform: Affine) -> Result<(), Error> {
        if !transform.is_finite() || !frame_ok(clip.frame) {
            return Err(Error::Geometry);
        }
        let area = self.area().clone();
        let Some((inverse, unit)) = device_inverse(transform) else {
            self.0 = self.0.empty();
            return Ok(());
        };
        let coverage = round_coverage(&area, &inverse, &clip.round(unit)?, None);
        self.0.keep(&coverage);
        Ok(())
    }

    pub fn fill_round(
        &mut self,
        outer: CornerClip,
        inner: Option<CornerClip>,
        transform: Affine,
        color: [f32; 4],
    ) -> Result<(), Error> {
        if !transform.is_finite() || !frame_ok(outer.frame) {
            return Err(Error::Geometry);
        }
        let Some((inverse, unit)) = device_inverse(transform) else {
            return Ok(());
        };
        let area = self.covered(transform.bounds(outer.frame));
        let outer = outer.round(unit)?;
        let inner = inner.map(|clip| clip.round(unit)).transpose()?;
        self.0.fill(
            color,
            &round_coverage(&area, &inverse, &outer, inner.as_ref()),
        );
        Ok(())
    }

    pub fn cross(&mut self, old: &Self, part: f32) -> Result<(), Error> {
        if self.area() != old.area() || !(0. ..=1.).contains(&part) {
            return Err(Error::Geometry);
        }
        self.0.cross(&old.0, part);
        Ok(())
    }

    pub fn keep_alpha(&mut self, mask: &Self) -> Result<(), Error> {
        if self.area() != mask.area() {
            return Err(Error::Geometry);
        }
        self.0.keep_alpha(&mask.0);
        Ok(())
    }

    pub fn composite(&mut self, layer: &Self, opacity: f32) -> Result<(), Error> {
        if !(0. ..=1.).contains(&opacity) {
            return Err(Error::Geometry);
        }
        self.0.composite(&layer.0, opacity);
        Ok(())
    }
}

fn device_inverse(t: Affine) -> Option<(Place, f64)> {
    let determinant = t.a * t.d - t.b * t.c;
    if determinant == 0. {
        return None;
    }
    let (a, b, c, d) = (
        t.d / determinant,
        -t.b / determinant,
        -t.c / determinant,
        t.a / determinant,
    );
    Some((
        Place {
            a,
            b,
            c,
            d,
            tx: (t.c * t.ty - t.d * t.tx) / determinant,
            ty: (t.b * t.tx - t.a * t.ty) / determinant,
        },
        determinant.abs().sqrt(),
    ))
}
