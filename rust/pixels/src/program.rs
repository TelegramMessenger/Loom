use crate::Error;
use crate::grid::{Color, Quality};
use crate::shape::{Bounds, Kind, Path, Place, Shape};

pub(crate) struct Program<'a> {
    numbers: &'a [f64],
}

impl<'a> Program<'a> {
    pub fn new(numbers: &'a [f64]) -> Self {
        Self { numbers }
    }

    pub fn is_empty(&self) -> bool {
        self.numbers.is_empty()
    }

    pub fn take(&mut self, count: usize) -> Result<&'a [f64], Error> {
        let (taken, rest) = self.numbers.split_at_checked(count).ok_or(Error::BadProgram)?;
        self.numbers = rest;
        Ok(taken)
    }

    pub fn array<const COUNT: usize>(&mut self) -> Result<[f64; COUNT], Error> {
        self.take(COUNT)?.try_into().map_err(|_| Error::BadProgram)
    }

    pub fn number(&mut self) -> Result<f64, Error> {
        self.array().map(|[number]| number)
    }

    pub fn count(&mut self) -> Result<usize, Error> {
        let number = self.number()?;
        if number >= 0.0 && number <= f64::from(u32::MAX) && number.fract() == 0.0 {
            Ok(number as usize)
        } else {
            Err(Error::BadProgram)
        }
    }

    pub fn flag(&mut self) -> Result<bool, Error> {
        match self.count()? {
            0 => Ok(false),
            1 => Ok(true),
            _ => Err(Error::BadProgram),
        }
    }

    pub fn color(&mut self) -> Result<Color, Error> {
        self.array::<4>().map(|color| color.map(|value| value as f32))
    }

    pub fn place(&mut self) -> Result<Place, Error> {
        let [a, b, c, d, tx, ty] = self.array()?;
        Ok(Place { a, b, c, d, tx, ty })
    }

    pub fn bounds(&mut self) -> Result<Bounds, Error> {
        let [min_x, min_y, max_x, max_y, mid_x, mid_y, width, height] = self.array()?;
        Ok(Bounds { min_x, min_y, max_x, max_y, mid_x, mid_y, width, height })
    }

    pub fn quality(&mut self) -> Result<Quality, Error> {
        match self.count()? {
            0 => Ok(Quality::High),
            1 => Ok(Quality::None),
            2 => Ok(Quality::Low),
            3 => Ok(Quality::Medium),
            _ => Err(Error::BadProgram),
        }
    }

    pub fn shape(&mut self, transform: &Place, inverse: Place) -> Result<Option<Shape>, Error> {
        let kind = match self.count()? {
            0 => Kind::Rect,
            1 => Kind::Ellipse,
            2 => Kind::Rounded(self.number()?),
            3 => return self.path(transform, inverse),
            _ => return Err(Error::BadProgram),
        };
        let (bounds, frame) = (self.bounds()?, self.array()?);
        Ok(Shape::new(kind, &bounds, transform, inverse, frame))
    }

    fn path(&mut self, transform: &Place, inverse: Place) -> Result<Option<Shape>, Error> {
        let mut path = Path::new(self.flag()?);
        for _ in 0..self.count()? {
            match self.count()? {
                0 => path.move_to(self.array()?),
                1 => path.line_to(self.array()?),
                2 => path.curve_to(self.array()?, self.array()?, self.array()?),
                3 => path.close(),
                _ => return Err(Error::BadProgram),
            }
        }
        path.close();
        let Some(bounds) = path.bounds() else { return Ok(None) };
        let corners = [
            transform.point(bounds.min_x, bounds.min_y),
            transform.point(bounds.max_x, bounds.min_y),
            transform.point(bounds.min_x, bounds.max_y),
            transform.point(bounds.max_x, bounds.max_y),
        ];
        let least = |axis: usize| corners.iter().fold(f64::INFINITY, |least, corner| least.min(corner[axis]));
        let most = |axis: usize| corners.iter().fold(f64::NEG_INFINITY, |most, corner| most.max(corner[axis]));
        let frame = [least(0), least(1), most(0), most(1)];
        Ok(Shape::new(Kind::Path(path), &bounds, transform, inverse, frame))
    }
}
