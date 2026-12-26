use std::borrow::Cow;
use std::collections::BTreeMap;

pub(crate) type Text<'a> = Cow<'a, str>;

macro_rules! names {
    ($($name:ident = $text:literal),+ $(,)?) => {
        #[derive(Clone, Copy, PartialEq, Eq)]
        pub(crate) enum Name { $($name),+ }

        impl Name {
            pub fn known(text: &str) -> Option<Self> {
                match text {
                    $($text => Some(Self::$name),)+
                    _ => None,
                }
            }

            pub fn text(self) -> &'static str {
                match self {
                    $(Self::$name => $text,)+
                }
            }
        }
    };
}

names!(
    Id = "id",
    Class = "class",
    Style = "style",
    Href = "href",
    XlinkHref = "xlink:href",
    ViewBox = "viewBox",
    PreserveAspectRatio = "preserveAspectRatio",
    X = "x",
    Y = "y",
    Width = "width",
    Height = "height",
    Transform = "transform",
    TransformOrigin = "transform-origin",
    TransformBox = "transform-box",
    Display = "display",
    Visibility = "visibility",
    Overflow = "overflow",
    Opacity = "opacity",
    Color = "color",
    Fill = "fill",
    FillOpacity = "fill-opacity",
    FillRule = "fill-rule",
    ClipRule = "clip-rule",
    ClipPath = "clip-path",
    ClipPathUnits = "clipPathUnits",
    Filter = "filter",
    Mask = "mask",
    PaintOrder = "paint-order",
    FontSize = "font-size",
    Stroke = "stroke",
    StrokeOpacity = "stroke-opacity",
    StrokeWidth = "stroke-width",
    StrokeLinecap = "stroke-linecap",
    StrokeLinejoin = "stroke-linejoin",
    StrokeMiterlimit = "stroke-miterlimit",
    StrokeDasharray = "stroke-dasharray",
    StrokeDashoffset = "stroke-dashoffset",
    Marker = "marker",
    MarkerStart = "marker-start",
    MarkerMid = "marker-mid",
    MarkerEnd = "marker-end",
    D = "d",
    PathLength = "pathLength",
    Points = "points",
    R = "r",
    Rx = "rx",
    Ry = "ry",
    Cx = "cx",
    Cy = "cy",
    X1 = "x1",
    Y1 = "y1",
    X2 = "x2",
    Y2 = "y2",
    Fx = "fx",
    Fy = "fy",
    Fr = "fr",
    GradientUnits = "gradientUnits",
    GradientTransform = "gradientTransform",
    SpreadMethod = "spreadMethod",
    Offset = "offset",
    StopColor = "stop-color",
    StopOpacity = "stop-opacity",
);

#[derive(Clone, Default)]
pub(crate) struct Attributes<'a> {
    present: u64,
    values: Vec<(Name, Text<'a>)>,
    pub others: BTreeMap<Text<'a>, Text<'a>>,
}

impl<'a> Attributes<'a> {
    pub fn for_each(&self, mut visit: impl FnMut(&str, &str)) {
        for (name, value) in &self.values {
            visit(name.text(), value);
        }
        for (name, value) in &self.others {
            visit(name, value);
        }
    }

    pub fn count(&self) -> usize {
        self.values.len() + self.others.len()
    }

    pub fn steps(&self, extra: usize) -> usize {
        let known: usize = self.values.iter().map(|(_, v)| 1 + v.len()).sum();
        let others: usize = self.others.iter().map(|(k, v)| 1 + k.len() + v.len()).sum();
        1 + ((extra + known + others + self.get(Name::Style).map_or(0, str::len)) >> 2)
    }

    pub fn get(&self, name: Name) -> Option<&str> {
        if self.present >> name as u64 & 1 == 0 {
            return None;
        }
        self.values
            .iter()
            .find(|(n, _)| *n == name)
            .map(|(_, v)| v.as_ref())
    }

    pub fn text(&self, name: Name) -> Option<&Text<'a>> {
        self.values.iter().find(|(n, _)| *n == name).map(|(_, v)| v)
    }

    pub fn set(&mut self, name: Name, value: impl Into<Text<'a>>) {
        match self.values.iter_mut().find(|(n, _)| *n == name) {
            Some(slot) => slot.1 = value.into(),
            None => self.values.push((name, value.into())),
        }
        self.present |= 1 << name as u64;
    }

    pub fn remove(&mut self, name: Name) {
        self.values.retain(|(n, _)| *n != name);
        self.present &= !(1 << name as u64);
    }

    pub fn named(&self, name: &str) -> Option<&str> {
        match Name::known(name) {
            Some(known) => self.get(known),
            None => self.others.get(name).map(AsRef::as_ref),
        }
    }

    pub fn set_named(&mut self, name: Text<'a>, value: Text<'a>) {
        match Name::known(&name) {
            Some(known) => self.set(known, value),
            None => {
                self.others.insert(name, value);
            }
        }
    }
}
