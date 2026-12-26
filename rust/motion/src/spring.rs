use crate::number::max;
use std::f64::consts::TAU;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spring {
    pub response: f64,
    pub damping: f64,
}

#[derive(Clone, Copy, Debug)]
pub enum SpringStep {
    Swinging { rate: f64, turn: f64, decay: f64, cosine: f64, sine: f64 },
    Critical { omega: f64, time: f64, decay: f64 },
    Slow { first: f64, second: f64, first_decay: f64, second_decay: f64 },
}

impl Spring {
    pub fn step(self, time: f64) -> SpringStep {
        let time = max(0.0, time);
        let (omega, damping) = (TAU / self.response, self.damping);
        if damping < 1.0 - 1e-9 {
            let turn = omega * (1.0 - damping * damping).sqrt();
            let decay = (-damping * omega * time).exp();
            let (sine, cosine) = (turn * time).sin_cos();
            return SpringStep::Swinging { rate: damping * omega, turn, decay, cosine, sine };
        }
        if (damping - 1.0).abs() <= 1e-9 {
            return SpringStep::Critical { omega, time, decay: (-omega * time).exp() };
        }
        let spread = (damping * damping - 1.0).sqrt();
        let (first, second) = (-omega * (damping - spread), -omega * (damping + spread));
        SpringStep::Slow { first, second, first_decay: (first * time).exp(), second_decay: (second * time).exp() }
    }
}

impl SpringStep {
    pub fn apply(&self, distance: f64, velocity: f64) -> (f64, f64) {
        match *self {
            Self::Swinging { rate, turn, decay, cosine, sine } => {
                let swing = (velocity + rate * distance) / turn;
                let place = distance * cosine + swing * sine;
                (decay * place, decay * (-rate * place + (-distance * turn * sine + swing * turn * cosine)))
            }
            Self::Critical { omega, time, decay } => {
                let push = velocity + omega * distance;
                let place = distance + push * time;
                (decay * place, decay * (push - omega * place))
            }
            Self::Slow { first, second, first_decay, second_decay } => {
                let late = (velocity - first * distance) / (second - first);
                let early = distance - late;
                (early * first_decay + late * second_decay, early * first * first_decay + late * second * second_decay)
            }
        }
    }
}
