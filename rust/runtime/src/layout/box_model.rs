use crate::model::Frame;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Insets {
    pub top: f64,
    pub leading: f64,
    pub bottom: f64,
    pub trailing: f64,
}

impl Insets {
    pub fn all(points: f64) -> Self {
        Self {
            top: points,
            leading: points,
            bottom: points,
            trailing: points,
        }
    }

    pub fn horizontal(self) -> f64 {
        self.leading + self.trailing
    }
    pub fn vertical(self) -> f64 {
        self.top + self.bottom
    }

    fn inset(self, size: Size) -> Size {
        Size {
            width: (size.width - self.horizontal()).max(0.0),
            height: (size.height - self.vertical()).max(0.0),
        }
    }

    pub fn placed(self, frame: Frame) -> Frame {
        Frame {
            x: frame.x + self.leading,
            y: frame.y + self.top,
            width: (frame.width - self.horizontal()).max(0.0),
            height: (frame.height - self.vertical()).max(0.0),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Length {
    #[default]
    Content,
    Points(f64),
    Fraction(f64),
    Fill,
}

impl Length {
    pub fn from_number(number: f64) -> Self {
        if number == f64::INFINITY {
            Self::Fill
        } else if number.is_nan() {
            Self::Content
        } else {
            Self::Points(number.clamp(-1e7, 1e7))
        }
    }

    pub fn from_text(text: &str) -> Self {
        if let Some(percent) = text.strip_suffix('%').and_then(crate::number::parse_double)
            && percent.is_finite()
            && percent >= 0.0
        {
            return Self::Fraction(percent.min(1000.0) / 100.0);
        }
        match text {
            "infinity" | "fill" | "inf" => Self::Fill,
            _ => crate::number::parse_double(text).map_or(Self::Content, Self::from_number),
        }
    }

    fn resolve(self, offered: f64) -> Option<f64> {
        match self {
            Self::Content => None,
            Self::Points(value) => Some(value),
            Self::Fraction(value) if offered.is_finite() => Some((offered * value).floor()),
            Self::Fraction(_) => None,
            Self::Fill => Some(f64::INFINITY),
        }
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Dimension {
    pub length: Length,
    pub min: Option<f64>,
    pub max: Option<f64>,
}

impl Dimension {
    fn offer(self, available: f64, fixed: Option<f64>, keep_minimum: bool) -> f64 {
        let mut value = fixed.filter(|v| v.is_finite()).unwrap_or(available);
        if keep_minimum && let Some(min) = self.min {
            value = value.max(min);
        }
        if let Some(max) = self.max.filter(|v| v.is_finite()) {
            value = value.min(max);
        }
        value
    }

    fn measured(self, content: f64, offered: f64, fixed: Option<f64>) -> f64 {
        match fixed {
            Some(value) if value.is_finite() => value,
            Some(_) if offered.is_finite() => offered,
            None if self.max == Some(f64::INFINITY) && offered.is_finite() => content.max(offered),
            _ => content,
        }
    }

    fn constrained(self, mut value: f64) -> f64 {
        if let Some(min) = self.min {
            value = value.max(min)
        }
        if let Some(max) = self.max.filter(|v| v.is_finite()) {
            value = value.min(max)
        }
        value
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct BoxStyle {
    pub width: Dimension,
    pub height: Dimension,
    pub padding: Insets,
    pub margin: Insets,
    pub aspect: Option<f64>,
}

#[derive(Clone, Copy, Debug)]
pub struct BoxMeasure {
    style: BoxStyle,
    proposal: Size,
    width: Option<f64>,
    height: Option<f64>,
    pub inner: Size,
}

impl BoxStyle {
    pub fn measure(self, outer: Size, keep_minimum_width: bool) -> BoxMeasure {
        let proposal = if self.margin == Insets::default() {
            outer
        } else {
            self.margin.inset(outer)
        };
        let width = self.width.length.resolve(outer.width);
        let height = self.height.length.resolve(outer.height);
        let inner = self.padding.inset(Size {
            width: self.width.offer(proposal.width, width, keep_minimum_width),
            height: self.height.offer(proposal.height, height, false),
        });
        BoxMeasure {
            style: self,
            proposal,
            width,
            height,
            inner,
        }
    }

    pub fn place(self, outer: Frame, mirrored_in: Option<f64>) -> Frame {
        let mut frame = if self.margin == Insets::default() {
            outer
        } else {
            self.margin.placed(outer)
        };
        if let Some(parent_width) = mirrored_in {
            frame.x = parent_width - (frame.x + frame.width);
        }
        frame
    }
}

impl BoxMeasure {
    pub fn finish(self, content: Size, only_offered_height: bool) -> Size {
        let s = self.style;
        let mut width = s.width.measured(
            content.width + s.padding.horizontal(),
            self.proposal.width,
            self.width,
        );
        let mut height = s.height.measured(
            content.height + s.padding.vertical(),
            self.proposal.height,
            self.height,
        );
        if let Some(aspect) = s.aspect.filter(|a| *a > 0.0) {
            let fills_height = self.width.is_none()
                && s.width.max != Some(f64::INFINITY)
                && s.height.max == Some(f64::INFINITY)
                && self.proposal.height.is_finite();
            if self.height.is_none()
                && !fills_height
                && (self.width.is_some() || content.height == 0.0 || only_offered_height)
            {
                height = width
                    .max(s.width.min.unwrap_or(0.0))
                    .min(s.width.max.unwrap_or(f64::INFINITY))
                    / aspect;
            } else if self.width.is_none() && (self.height.is_some() || fills_height) {
                height = s.height.constrained(height);
                width = height * aspect;
            }
        }
        Size {
            width: (s.width.constrained(width).max(0.0) + s.margin.horizontal()).max(0.0),
            height: (s.height.constrained(height).max(0.0) + s.margin.vertical()).max(0.0),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Alignment {
    Start,
    #[default]
    Center,
    End,
    Stretch,
}

impl Alignment {
    pub fn axes(name: &str) -> [Self; 2] {
        let name = name.to_lowercase();
        match name.as_str() {
            "" => [Self::Start; 2],
            "center" | "middle" => [Self::Center; 2],
            "stretch" | "fill" => [Self::Stretch; 2],
            _ => {
                let x = if ["leading", "start", "left"]
                    .iter()
                    .any(|s| name.contains(s))
                {
                    Self::Start
                } else if ["trailing", "end", "right"]
                    .iter()
                    .any(|s| name.contains(s))
                {
                    Self::End
                } else {
                    Self::Center
                };
                let y = if name.contains("top") {
                    Self::Start
                } else if name.contains("bottom") {
                    Self::End
                } else {
                    Self::Center
                };
                [x, y]
            }
        }
    }

    pub fn offset(self, free: f64, rounding: CenterRounding, overflow: bool) -> f64 {
        if !free.is_finite() || free == 0.0 || (free < 0.0 && !overflow) {
            return 0.0;
        }
        match self {
            Self::Start | Self::Stretch => 0.0,
            Self::End => free,
            Self::Center => rounding.center(free),
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub enum CenterRounding {
    Exact,
    Floor(f64),
    Nearest(f64),
}

impl CenterRounding {
    fn center(self, free: f64) -> f64 {
        match self {
            Self::Exact => free / 2.0,
            Self::Floor(unit) => (free / 2.0 * unit.max(1.0)).floor() / unit.max(1.0),
            Self::Nearest(unit) => (free / 2.0 * unit.max(1.0)).round() / unit.max(1.0),
        }
    }
}
