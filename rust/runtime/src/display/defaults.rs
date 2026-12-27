use super::theme::{Ink, Rgba, Theme};
use crate::layout::page::PageLayout;

#[derive(Clone, Copy)]
pub(super) enum Named {
    Text,
    Separator,
    Clear,
    Black,
}

impl Named {
    const ALL: [Self; 4] = [Self::Text, Self::Separator, Self::Clear, Self::Black];

    fn name(self) -> &'static str {
        match self {
            Self::Text => "text",
            Self::Separator => "separator",
            Self::Clear => "clear",
            Self::Black => "black",
        }
    }
}

#[derive(Clone, Copy, Default)]
pub(crate) struct Defaults([Rgba; Named::ALL.len()]);

impl Defaults {
    pub fn of(theme: &Theme) -> Self {
        Self(Named::ALL.map(|named| theme.token(named.name())))
    }
}

impl PageLayout {
    #[inline(always)]
    pub(super) fn color(&self, ink: Ink, named: Named) -> Rgba {
        let color = match ink.shown() {
            Some(ink) => self.theme.rgba(ink),
            None => self.defaults.0[named as usize],
        };
        debug_assert_eq!(color, self.theme.color(ink, named.name()));
        color
    }
}
