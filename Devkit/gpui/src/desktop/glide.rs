#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Momentum {
    #[default]
    Fingers,
    Waits(f64),
    Moves(f64),
    Dropped(f64),
}

impl Momentum {
    const GAP: f64 = 0.25;

    pub fn lifted(taken: bool, time: f64) -> Self {
        if taken { Self::Dropped(time) } else { Self::Waits(time) }
    }

    pub fn continues(self, time: f64) -> bool {
        match self {
            Self::Fingers => false,
            Self::Waits(last) | Self::Moves(last) | Self::Dropped(last) => (0. ..=Self::GAP).contains(&(time - last)),
        }
    }

    pub fn next(self, is_zero: bool, time: f64, step: impl FnOnce() -> bool) -> Self {
        match self {
            Self::Fingers => self,
            Self::Dropped(_) => Self::Dropped(time),
            Self::Waits(_) if is_zero => Self::Waits(time),
            Self::Waits(_) | Self::Moves(_) => {
                if step() && !is_zero { Self::Moves(time) } else { Self::Dropped(time) }
            }
        }
    }
}
